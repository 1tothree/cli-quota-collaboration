param(
    [Parameter(Mandatory=$true)][string]$PromptFile,
    [string]$WorkDir = (Get-Location).Path,
    [string]$Model = "gemini-3-flash-preview",
    [ValidateSet("auto_edit", "plan")][string]$Mode = "auto_edit",
    [string[]]$IncludeDir = @(),
    [string]$Project = "",
    [string]$TaskType = "cli_task",
    [string]$ProxyUrl = "",
    # 0 = auto by mode (plan=60s, auto_edit=120s); pass >0 to override
    [int]$TimeoutSec = 0,
    [switch]$NoLog,
    [string]$LogCsv = (Join-Path (Split-Path $PSScriptRoot -Parent) "dispatch_log.csv"),
    [ValidateSet("pool", "account")][string]$KeyMode = "pool",
    [string]$KeysFile = (Join-Path $env:USERPROFILE ".gemini\gemini_keys.txt"),
    [string]$KeyStateFile = (Join-Path $env:USERPROFILE ".gemini\gemini_key_state.json"),
    [int]$CooldownSec = 60
)

# 1. Validation (EAP is still the default here so Write-Error prints instead of throwing
#    and the following `exit 1` really runs)
if (-not (Test-Path $PromptFile)) { Write-Error "Prompt file not found: $PromptFile"; exit 1 }
if (-not (Test-Path $WorkDir)) { Write-Error "Work directory not found: $WorkDir"; exit 1 }
$PromptFile = (Resolve-Path $PromptFile).Path
$WorkDir = (Resolve-Path $WorkDir).Path
if ([string]::IsNullOrWhiteSpace($Project)) { $Project = Split-Path $WorkDir -Leaf }

$Project = $Project.Trim()
if ([string]::IsNullOrWhiteSpace($Project) -or $Project -eq "scratch") {
    Write-Error "Invalid -Project '$Project': must be a real project name (not empty, not 'scratch')."
    exit 1
}
$TaskType = $TaskType.Trim()
if ([string]::IsNullOrWhiteSpace($TaskType) -or $TaskType -ieq "cli_task" -or $TaskType -ieq "script") {
    Write-Error "Invalid -TaskType '$TaskType': must be a descriptive type (not empty, not 'cli_task' or 'script')."
    exit 1
}

$ErrorActionPreference = "Stop"

# Mode-aware timeout: explicit >0 wins, otherwise plan=60s / auto_edit=120s
$effectiveTimeoutSec = if ($TimeoutSec -gt 0) { $TimeoutSec } elseif ($Mode -eq "plan") { 60 } else { 120 }

# 2. Environment & path injection (front-load modern Node, avoid the legacy v16 install)
$nodeDir = Join-Path $env:ProgramFiles "nodejs"; if (Test-Path $nodeDir) { $env:PATH = "$nodeDir;$env:PATH" }
# Node's fetch ignores the system proxy, so set the env vars it does read
if (-not [string]::IsNullOrWhiteSpace($ProxyUrl) -and [string]::IsNullOrWhiteSpace($env:HTTPS_PROXY)) {
    $env:HTTP_PROXY = $ProxyUrl
    $env:HTTPS_PROXY = $ProxyUrl
}

# 3. Locate gemini.cmd
$geminiCmd = $null; try { $geminiCmd = (Get-Command gemini.cmd -ErrorAction Stop).Source } catch {}
if (-not $geminiCmd) {
    $fallback = Join-Path $env:APPDATA "npm\gemini.cmd"
    if (Test-Path $fallback) { $geminiCmd = $fallback }
}
if (-not $geminiCmd) { Write-Error "gemini.cmd not found on PATH or under $env:APPDATA\npm"; exit 1 }

# 4. Build arguments
$argsList = @("-p", "Follow stdin.", "--skip-trust", "--approval-mode", $Mode, "-m", $Model, "-o", "json")
foreach ($d in $IncludeDir) {
    if (-not $d) { continue }
    $full = if ([System.IO.Path]::IsPathRooted($d)) { $d } else { Join-Path $WorkDir $d }
    if (Test-Path $full) { $argsList += "--include-directories", $full }
}

# 4.1 Key pool loading + cross-process mutex helpers
$effectiveKeyMode = $KeyMode
$poolKeys = @()
if ($KeyMode -eq "pool" -and (Test-Path $KeysFile)) {
    $rawLines = [System.IO.File]::ReadAllLines($KeysFile, [System.Text.Encoding]::UTF8)
    $poolKeys = @($rawLines | ForEach-Object { $_.Trim() } | Where-Object { $_ -and -not $_.StartsWith("#") })
}
if ($KeyMode -eq "pool" -and $poolKeys.Count -eq 0) { $effectiveKeyMode = "account" }

function Select-GeminiKeyFromPool {
    param(
        [string[]]$Keys,
        [string]$StateFile,
        [int[]]$ExcludeIndices = @()
    )
    if (-not $Keys -or $Keys.Count -eq 0) { return $null }
    $mutex = New-Object System.Threading.Mutex($false, "Global\AgyGeminiKeyPoolMutex")
    $hasMutex = $false
    try {
        try { $hasMutex = $mutex.WaitOne(5000) } catch [System.Threading.AbandonedMutexException] { $hasMutex = $true }
        if (-not $hasMutex) { Write-Warning "Key pool mutex timeout (5000ms); no key selected."; return $null }

        $nextIndex = 0
        $cooldowns = @{}
        if (Test-Path $StateFile) {
            try {
                $state = [System.IO.File]::ReadAllText($StateFile, [System.Text.Encoding]::UTF8) | ConvertFrom-Json
                if ($null -ne $state.next_index) { $nextIndex = [int]$state.next_index }
                if ($state.cooldowns) {
                    foreach ($p in $state.cooldowns.PSObject.Properties) { $cooldowns[$p.Name] = [string]$p.Value }
                }
            } catch {
                $nextIndex = 0; $cooldowns = @{}
            }
        }
        if ($nextIndex -lt 0 -or $nextIndex -ge $Keys.Count) { $nextIndex = 0 }

        $chosen = -1
        for ($step = 0; $step -lt $Keys.Count; $step++) {
            $i = ($nextIndex + $step) % $Keys.Count
            if ($ExcludeIndices -contains $i) { continue }
            if ($cooldowns.ContainsKey("$i")) {
                $until = $null
                try { $until = [datetimeoffset]::Parse([string]$cooldowns["$i"]) } catch { $until = $null }
                if ($until -and $until -gt [datetimeoffset](Get-Date)) { continue }
            }
            $chosen = $i
            break
        }

        if ($chosen -lt 0) { return $null }

        $nextIndex = ($chosen + 1) % $Keys.Count
        try {
            $parent = Split-Path $StateFile -Parent
            if ($parent -and -not (Test-Path $parent)) { New-Item -ItemType Directory -Path $parent -Force | Out-Null }
            $payload = [ordered]@{ next_index = $nextIndex; cooldowns = $cooldowns } | ConvertTo-Json -Depth 5
            [System.IO.File]::WriteAllText($StateFile, $payload, (New-Object System.Text.UTF8Encoding($false)))
        } catch {
            Write-Warning "Key state write failed: $($_.Exception.Message)"
        }

        return @{ Index = $chosen; Key = $Keys[$chosen]; Label = "key#$($chosen + 1)" }
    } finally {
        if ($mutex) {
            if ($hasMutex) { try { $mutex.ReleaseMutex() } catch {} }
            $mutex.Dispose()
        }
    }
}

function Mark-GeminiKeyCooldown {
    param(
        [string]$StateFile,
        [int]$Index,
        [int]$Sec
    )
    $mutex = New-Object System.Threading.Mutex($false, "Global\AgyGeminiKeyPoolMutex")
    $hasMutex = $false
    try {
        try { $hasMutex = $mutex.WaitOne(5000) } catch [System.Threading.AbandonedMutexException] { $hasMutex = $true }
        if (-not $hasMutex) { Write-Warning "Key pool mutex timeout (5000ms); cooldown not recorded."; return }

        $nextIndex = 0
        $cooldowns = @{}
        if (Test-Path $StateFile) {
            try {
                $state = [System.IO.File]::ReadAllText($StateFile, [System.Text.Encoding]::UTF8) | ConvertFrom-Json
                if ($null -ne $state.next_index) { $nextIndex = [int]$state.next_index }
                if ($state.cooldowns) {
                    foreach ($p in $state.cooldowns.PSObject.Properties) { $cooldowns[$p.Name] = [string]$p.Value }
                }
            } catch {}
        }
        $cooldowns["$Index"] = (Get-Date).AddSeconds($Sec).ToString("o")
        try {
            $parent = Split-Path $StateFile -Parent
            if ($parent -and -not (Test-Path $parent)) { New-Item -ItemType Directory -Path $parent -Force | Out-Null }
            $payload = [ordered]@{ next_index = $nextIndex; cooldowns = $cooldowns } | ConvertTo-Json -Depth 5
            [System.IO.File]::WriteAllText($StateFile, $payload, (New-Object System.Text.UTF8Encoding($false)))
        } catch {
            Write-Warning "Key state write failed: $($_.Exception.Message)"
        }
    } finally {
        if ($mutex) {
            if ($hasMutex) { try { $mutex.ReleaseMutex() } catch {} }
            $mutex.Dispose()
        }
    }
}

# 5. Thread-safe output collector (C# event handlers run off the PowerShell runspace,
#    so redirect reads never deadlock while the main thread waits on the process)
if (-not ("AgyProcCollector" -as [type])) {
    Add-Type -TypeDefinition @'
using System;
using System.Text;
using System.Diagnostics;

public sealed class AgyProcCollector
{
    private readonly StringBuilder _out = new StringBuilder();
    private readonly StringBuilder _err = new StringBuilder();
    private readonly object _gate = new object();

    public void OnOut(object sender, DataReceivedEventArgs e)
    {
        if (e.Data == null) return;
        lock (_gate) { _out.Append(e.Data).Append("\n"); }
    }

    public void OnErr(object sender, DataReceivedEventArgs e)
    {
        if (e.Data == null) return;
        lock (_gate) { _err.Append(e.Data).Append("\n"); }
    }

    public string StdOut { get { lock (_gate) { return _out.ToString(); } } }
    public string StdErr { get { lock (_gate) { return _err.ToString(); } } }

    public static void Attach(Process p, AgyProcCollector c)
    {
        p.OutputDataReceived += c.OnOut;
        p.ErrorDataReceived += c.OnErr;
    }
}
'@
}

$stdoutText = ""; $stderrText = ""
$exitCode = 0; $timedOut = $false; $isError = $false; $proc = $null
$startTime = Get-Date
$retries = 0
$activeKeyLabel = "account"

$inner = ($argsList | ForEach-Object { if ($_ -match '[\s"]') { '"{0}"' -f $_ } else { $_ } }) -join " "
$comSpec = if ($env:ComSpec) { $env:ComSpec } else { "cmd.exe" }

$attempt = 0
$maxAttempts = if ($effectiveKeyMode -eq "pool") { [Math]::Max(1, $poolKeys.Count) } else { 1 }
$triedIndices = @()

try {
    while ($true) {
        $picked = $null
        if ($effectiveKeyMode -eq "pool") {
            try {
                $picked = Select-GeminiKeyFromPool -Keys $poolKeys -StateFile $KeyStateFile -ExcludeIndices $triedIndices
            } catch {
                Write-Warning "Key pool selection failed: $($_.Exception.Message)"
                $picked = $null
            }
            if (-not $picked) {
                $isError = $true
                $exitCode = 1
                $stderrText = "All Gemini API keys in pool are cooling down or exhausted."
                break
            }
            $activeKeyLabel = [string]$picked.Label
        } else {
            $activeKeyLabel = "account"
        }

        # A fresh collector and ProcessStartInfo are required per attempt because the
        # event handlers and StandardInput stream are bound to a single process instance.
        $collector = New-Object AgyProcCollector
        $stdoutText = ""; $stderrText = ""
        $exitCode = 0; $timedOut = $false; $isError = $false; $proc = $null

        $psi = New-Object System.Diagnostics.ProcessStartInfo
        $psi.FileName = $comSpec
        $psi.Arguments = '/c ""{0}" {1}"' -f $geminiCmd, $inner
        $psi.WorkingDirectory = $WorkDir
        $psi.UseShellExecute = $false
        $psi.CreateNoWindow = $true
        $psi.RedirectStandardInput = $true
        $psi.RedirectStandardOutput = $true
        $psi.RedirectStandardError = $true
        $psi.StandardOutputEncoding = [System.Text.Encoding]::UTF8
        $psi.StandardErrorEncoding = [System.Text.Encoding]::UTF8

        # Inject the key only into the child process environment; never touch $env:GEMINI_API_KEY
        if ($effectiveKeyMode -eq "pool") {
            $psi.EnvironmentVariables["GEMINI_API_KEY"] = [string]$picked.Key
            if ($psi.EnvironmentVariables.ContainsKey("GOOGLE_API_KEY")) { $psi.EnvironmentVariables.Remove("GOOGLE_API_KEY") }
        } else {
            if ($psi.EnvironmentVariables.ContainsKey("GEMINI_API_KEY")) { $psi.EnvironmentVariables.Remove("GEMINI_API_KEY") }
            if ($psi.EnvironmentVariables.ContainsKey("GOOGLE_API_KEY")) { $psi.EnvironmentVariables.Remove("GOOGLE_API_KEY") }
        }

        try {
            $promptContent = [System.IO.File]::ReadAllText($PromptFile, [System.Text.Encoding]::UTF8)
            $proc = New-Object System.Diagnostics.Process
            $proc.StartInfo = $psi
            if (-not $proc.Start()) { throw "Failed to start process: $geminiCmd" }
            [AgyProcCollector]::Attach($proc, $collector)
            $proc.BeginOutputReadLine()
            $proc.BeginErrorReadLine()

            $utf8NoBomStdin = New-Object System.Text.UTF8Encoding($false)
            $sw = New-Object System.IO.StreamWriter($proc.StandardInput.BaseStream, $utf8NoBomStdin)
            $sw.Write($promptContent)
            $sw.Flush()
            $sw.Close()

            if ($effectiveTimeoutSec -gt 0) {
                if (-not $proc.WaitForExit($effectiveTimeoutSec * 1000)) {
                    $timedOut = $true
                    & $comSpec /c "taskkill /T /F /PID $($proc.Id) >nul 2>&1" | Out-Null
                    if ($proc.WaitForExit(10000)) { $proc.WaitForExit() }
                    $exitCode = 124
                } else {
                    $proc.WaitForExit()
                    $exitCode = $proc.ExitCode
                }
            } else {
                $proc.WaitForExit()
                $exitCode = $proc.ExitCode
            }

            $stdoutText = $collector.StdOut
            $stderrText = $collector.StdErr
        } catch {
            Write-Warning "Execution failed: $($_.Exception.Message)"
            $isError = $true
            if ($exitCode -eq 0) { $exitCode = 1 }
            if ($proc) {
                try { if (-not $proc.HasExited) { & $comSpec /c "taskkill /T /F /PID $($proc.Id) >nul 2>&1" | Out-Null } } catch {}
            }
            try { $stdoutText = $collector.StdOut; $stderrText = $collector.StdErr } catch {}
        } finally {
            if ($proc) { try { $proc.Dispose() } catch {}; $proc = $null }
        }

        # Rate-limit / quota fuse: cool this key down and rotate to the next candidate
        $combined = "$stdoutText`n$stderrText"
        if ($exitCode -ne 0 -and $combined -match '(?i)(429|RESOURCE_EXHAUSTED|quota exceeded|rate limit|too many requests)') {
            if ($effectiveKeyMode -eq "pool" -and ($attempt + 1) -lt $maxAttempts) {
                Mark-GeminiKeyCooldown -StateFile $KeyStateFile -Index ([int]$picked.Index) -Sec $CooldownSec
                $triedIndices += [int]$picked.Index
                $retries++
                Write-Warning "[dispatch_gemini] $($picked.Label) hit 429/quota, cooling down ${CooldownSec}s and retrying..."
                $attempt++
                continue
            }
        }
        break
    }
} catch {
    Write-Warning "Execution failed: $($_.Exception.Message)"
    $isError = $true
    if ($exitCode -eq 0) { $exitCode = 1 }
} finally {
    # 6. Parsing + logging always run, so a crash or timeout still leaves exactly one ledger row
    $durSec = [math]::Round(((Get-Date) - $startTime).TotalSeconds, 1)
    if ($proc) { $proc.Dispose() }

    $resultText = ""; $json = $null
    $inTok = 0; $cacheTok = 0; $outTok = 0
    $rawText = (@($stdoutText, $stderrText) | Where-Object { -not [string]::IsNullOrWhiteSpace($_) }) -join "`n"

    # Skip leading plain-text warnings such as "Ripgrep is not available."
    foreach ($cand in @($stdoutText, $rawText)) {
        if ([string]::IsNullOrWhiteSpace($cand)) { continue }
        $lines = $cand -split "`r?`n"; $braceLine = -1
        for ($i = 0; $i -lt $lines.Count; $i++) {
            if ($lines[$i].TrimStart().StartsWith("{")) { $braceLine = $i; break }
        }
        if ($braceLine -lt 0) { continue }
        try { $json = ($lines[$braceLine..($lines.Count - 1)] -join "`n") | ConvertFrom-Json } catch { $json = $null }
        if ($json) { break }
    }

    if ($json) {
        $resultText = [string]$json.response
        if ($json.stats -and $json.stats.models) {
            foreach ($prop in $json.stats.models.PSObject.Properties) {
                $t = $prop.Value.tokens
                if (-not $t) { continue }
                if ($t.input) { $inTok += [int64]$t.input }
                if ($t.cached) { $cacheTok += [int64]$t.cached }
                if ($t.candidates) { $outTok += [int64]$t.candidates }
                if ($t.thoughts) { $outTok += [int64]$t.thoughts }
            }
        }
    } else {
        $resultText = if ($rawText) { $rawText } else { "No output from Gemini." }
        if ($exitCode -ne 0) { $isError = $true }
    }

    $statusFinal = if ($timedOut) { "timeout" } elseif ($exitCode -eq 0 -and -not $isError) { "ok" } else { "error" }

    # Compact failure tail: last 2 non-empty lines, sanitized for CSV + terminal
    $errSummary = ""
    if ($statusFinal -ne "ok") {
        $errSrc = if (-not [string]::IsNullOrWhiteSpace($stderrText)) { $stderrText } else { $stdoutText }
        if (-not [string]::IsNullOrWhiteSpace($errSrc)) {
            $tailLines = @($errSrc -split "`r?`n" | Where-Object { -not [string]::IsNullOrWhiteSpace($_) -and $_.Trim() -notmatch '^[\{\}\[\],]+$' })
            if ($tailLines.Count -gt 2) { $tailLines = $tailLines[($tailLines.Count - 2)..($tailLines.Count - 1)] }
            $errSummary = (($tailLines -join " ") -replace '"', "'" -replace ',', ';' -replace '\s+', ' ').Trim()
            if ($errSummary.Length -gt 160) { $errSummary = $errSummary.Substring(0, 160) }
        }
    }
    $errSuffix = if ($errSummary) { "; err=$errSummary" } else { "" }

    # CSV logging (UTF-8 without BOM, append-only, serialized by a named mutex)
    if (-not $NoLog) {
        $mutex = $null; $hasMutex = $false
        try {
            $mutex = New-Object System.Threading.Mutex($false, "Global\AgyDispatchLogCsvMutex")
            try { $hasMutex = $mutex.WaitOne(5000) } catch [System.Threading.AbandonedMutexException] { $hasMutex = $true }

            if (-not $hasMutex) {
                Write-Warning "CSV log mutex timeout (5000ms); row for this run was not written."
            } else {
                $utf8NoBom = New-Object System.Text.UTF8Encoding($false)
                if (-not (Test-Path $LogCsv)) {
                    [System.IO.File]::WriteAllText($LogCsv, "date,project,task_type,model,status,retries,notes`n", $utf8NoBom)
                } elseif ((Get-Item $LogCsv).Length -gt 0) {
                    $stream = [System.IO.File]::Open($LogCsv, 'Open', 'Read')
                    $stream.Seek(-1, 'End') | Out-Null
                    $lastByte = $stream.ReadByte()
                    $stream.Close()
                    if ($lastByte -ne 0x0A -and $lastByte -ne 0x0D) { [System.IO.File]::AppendAllText($LogCsv, "`n", $utf8NoBom) }
                }
                $timestamp = (Get-Date).ToString("yyyy-MM-ddTHH:mm:ss+08:00")
                $logLine = "{0},{1},{2},{3},{4},{5},""0.00; dur={6}s; in={7}(cache={8}); out={9}; key={10}{11}""`n" -f $timestamp, $Project, $TaskType, $Model, $statusFinal, $retries, $durSec, $inTok, $cacheTok, $outTok, $activeKeyLabel, $errSuffix
                [System.IO.File]::AppendAllText($LogCsv, $logLine, $utf8NoBom)
            }
        } catch {
            Write-Warning "Logging to CSV failed: $($_.Exception.Message)"
        } finally {
            if ($mutex) {
                if ($hasMutex) { try { $mutex.ReleaseMutex() } catch {} }
                $mutex.Dispose()
            }
        }
    }

    # 7. Output
    Write-Host "[dispatch_gemini] status=$statusFinal model=$Model mode=$Mode dur=$($durSec)s in=$inTok cache=$cacheTok out=$outTok key=$activeKeyLabel retries=$retries$errSuffix"
    Write-Output $resultText
}

exit $exitCode
