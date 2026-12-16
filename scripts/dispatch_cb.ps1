param(
    [Parameter(Mandatory=$true)]
    [string]$PromptFile,

    [string]$WorkDir = (Get-Location).Path,

    [string]$Model = "deepseek-v4.1-flash",

    [ValidateSet("acceptEdits", "plan")]
    [string]$Mode = "acceptEdits",

    [string[]]$AddDir = @(),

    [string]$Project = "",

    [string]$TaskType = "cli_task",

    [switch]$NoLog,

    [int]$TimeoutSec = 180,

    # 0 disables the periodic local progress heartbeat
    [int]$HeartbeatSec = 60,

    # 0 disables stall kill; kills process if stdout/stderr/trace show zero growth for N seconds
    [int]$StallTimeoutSec = 90,

    # Auto-retry once on stall (switch account; upgrade free model to deepseek-v4.1-flash)
    [bool]$RetryOnStall = $true,

    # Fallback model when a deepseek model stalls and is retried
    [string]$StallFallbackModel = "hy4flash-free",

    [switch]$Force,

    [ValidateSet("auto", "acc1", "acc2", "acc3")]
    [string]$Account = "auto",

    [string]$LogCsv = (Join-Path (Split-Path $PSScriptRoot -Parent) "dispatch_log.csv"),

    [string]$CreditsJson = (Join-Path $env:USERPROFILE ".codebuddy_profiles\account_credits.json")
)

$accountProfiles = [ordered]@{
    acc1 = $env:USERPROFILE
    acc2 = (Join-Path $env:USERPROFILE ".codebuddy_profiles\acc2")
    acc3 = (Join-Path $env:USERPROFILE ".codebuddy_profiles\acc3")
}

function Sync-AccountCredits {
    param(
        [string]$jsonPath,
        [string[]]$availableAccs = @(),
        [string]$deductAcc = $null,
        [double]$deductAmount = 0.0,
        [switch]$PickFreeAcc
    )
    $mutex = New-Object System.Threading.Mutex($false, "Global\AgyDispatchCreditsMutex")
    $hasMutex = $false
    $cfg = $null
    $pickedFreeOut = $null
    try {
        $hasMutex = $mutex.WaitOne(5000)
        if (-not (Test-Path $jsonPath)) { throw "[dispatch_cb] Credits JSON not found: $jsonPath" }
        $raw = [System.IO.File]::ReadAllText($jsonPath, [System.Text.Encoding]::UTF8)
        $cfg = $raw | ConvertFrom-Json
        
        $today = (Get-Date).ToString("yyyy-MM-dd")
        $lastGrantDate = [datetime]::ParseExact($cfg.last_grant_date, "yyyy-MM-dd", $null)
        $days = ((Get-Date).Date - $lastGrantDate.Date).Days
        
        $changed = $false
        if ($days -gt 0) {
            foreach ($accName in $cfg.accounts.PSObject.Properties.Name) {
                $acc = $cfg.accounts.$accName
                $acc.balance = [math]::Round($acc.balance + ($days * $cfg.daily_grant), 2)
                $acc.spent_today = 0.0
                $acc.last_spent_date = $today
            }
            $cfg.last_grant_date = $today
            $changed = $true
        } else {
            foreach ($accName in $cfg.accounts.PSObject.Properties.Name) {
                $acc = $cfg.accounts.$accName
                if ($acc.last_spent_date -ne $today) {
                    $acc.spent_today = 0.0
                    $acc.last_spent_date = $today
                    $changed = $true
                }
            }
        }

        if ($deductAcc -and $deductAmount -gt 0) {
            $acc = $cfg.accounts.$deductAcc
            $acc.balance = [math]::Round([math]::Max(0.0, $acc.balance - $deductAmount), 2)
            $acc.spent_today = [math]::Round($acc.spent_today + $deductAmount, 2)
            $changed = $true
        }

        if ($cfg.mode -eq "equalize" -and $availableAccs.Count -gt 0) {
            $balances = @()
            foreach ($a in $availableAccs) { 
                if ($cfg.accounts.$a) { $balances += [double]$cfg.accounts.$a.balance }
            }
            if ($balances.Count -gt 0) {
                $maxBal = ($balances | Measure-Object -Maximum).Maximum
                $minBal = ($balances | Measure-Object -Minimum).Minimum
                if (($maxBal - $minBal) -le $cfg.equalize_threshold) {
                    $cfg.mode = "daily_even"
                    $changed = $true
                }
            }
        }

        # Round-robin across available accounts for non-deepseek (free) models
        if ($PickFreeAcc -and $availableAccs.Count -gt 0) {
            if (-not ($cfg.PSObject.Properties.Name -contains "free_rr_index")) {
                $cfg | Add-Member -NotePropertyName free_rr_index -NotePropertyValue 0 -Force
            }
            $idx = [int]$cfg.free_rr_index
            if ($idx -lt 0) { $idx = 0 }
            $pickedFreeOut = $availableAccs[$idx % $availableAccs.Count]
            $cfg.free_rr_index = ($idx + 1) % $availableAccs.Count
            $changed = $true
        }

        if ($changed) {
            $jsonStr = $cfg | ConvertTo-Json -Depth 10
            [System.IO.File]::WriteAllText($jsonPath, $jsonStr, (New-Object System.Text.UTF8Encoding($false)))
        }

        # In-memory only: never persisted into the JSON ledger
        if ($pickedFreeOut) {
            $cfg | Add-Member -NotePropertyName picked_free_acc -NotePropertyValue $pickedFreeOut -Force
        }
    } finally {
        if ($hasMutex) { $mutex.ReleaseMutex() }
    }
    return $cfg
}

function Get-ActiveInflightLocks {
    param(
        [string]$LockDir,
        [string[]]$TrackedAccs = @()
    )
    $counts = @{}
    foreach ($a in $TrackedAccs) { $counts[$a] = 0 }
    if (-not (Test-Path $LockDir)) { return $counts }
    $now = Get-Date
    foreach ($f in @(Get-ChildItem -Path $LockDir -Filter "*.lock" -File -ErrorAction SilentlyContinue)) {
        $m = [regex]::Match($f.Name, '^(.+)_(\d+)\.lock$')
        if (-not $m.Success) { continue }
        $lockAcc = $m.Groups[1].Value
        $lockPid = 0
        [int]::TryParse($m.Groups[2].Value, [ref]$lockPid) | Out-Null
        $stale = $false
        if (($now - $f.CreationTime).TotalSeconds -gt 600) {
            $stale = $true
        } elseif ($lockPid -le 0) {
            $stale = $true
        } else {
            try {
                $p = Get-Process -Id $lockPid -ErrorAction Stop
                if ($p.HasExited) { $stale = $true }
            } catch {
                $stale = $true
            }
        }
        if ($stale) {
            Remove-Item -LiteralPath $f.FullName -Force -ErrorAction SilentlyContinue
            continue
        }
        if ($counts.ContainsKey($lockAcc)) { $counts[$lockAcc] = [int]$counts[$lockAcc] + 1 }
    }
    return $counts
}

function Get-TraceStartPrompt {
    param([string]$Path)
    try {
        $sr = New-Object System.IO.StreamReader($Path, [System.Text.Encoding]::UTF8)
        try {
            $firstLine = $sr.ReadLine()
        } finally {
            $sr.Close()
        }
        if ([string]::IsNullOrWhiteSpace($firstLine)) { return "" }
        $obj = $firstLine | ConvertFrom-Json
        if ($obj.type -eq "trace_start" -and $obj.trace -and $obj.trace.prompt -ne $null) {
            return [string]$obj.trace.prompt
        }
    } catch {}
    return ""
}

function Select-MatchingTrace {
    param(
        [object[]]$Candidates,
        [string]$PromptSig
    )
    if (-not $Candidates -or $Candidates.Count -eq 0) { return $null }
    $sig30 = if ($PromptSig) { if ($PromptSig.Length -gt 30) { $PromptSig.Substring(0, 30) } else { $PromptSig } } else { "" }
    if ($sig30) {
        $matched = @()
        foreach ($c in $Candidates) {
            $tp = Get-TraceStartPrompt -Path $c.FullName
            if ([string]::IsNullOrEmpty($tp)) { continue }
            if ($tp.Contains($sig30)) { $matched += $c; continue }
            $tpNorm = ($tp -replace '\s+', ' ').Trim()
            if ($tpNorm.Contains($sig30)) { $matched += $c }
        }
        if ($matched.Count -gt 0) {
            return @($matched | Sort-Object LastWriteTime -Descending)[0]
        }
    }
    if ($Candidates.Count -eq 1) { return $Candidates[0] }
    return $null
}

# 1. Validation
if (-not (Test-Path $PromptFile)) { Write-Error "Prompt file not found: $PromptFile"; exit 1 }
if (-not (Test-Path $WorkDir)) { Write-Error "Work directory not found: $WorkDir"; exit 1 }

if ([string]::IsNullOrWhiteSpace($Project) -or $Project -ieq "scratch") {
    Write-Error "[dispatch_cb] INVALID PROJECT: '$Project'. Must not be empty or 'scratch'."
    exit 1
}
if ([string]::IsNullOrWhiteSpace($TaskType) -or $TaskType -ieq "cli_task" -or $TaskType -ieq "script") {
    Write-Error "[dispatch_cb] INVALID TASK_TYPE: '$TaskType'. Must not be empty, 'cli_task' or 'script'."
    exit 1
}

$cbExe = $env:CODEBUDDY_EXE
if (-not $cbExe) {
    $cmd = Get-Command codebuddy.exe -ErrorAction SilentlyContinue
    if ($cmd) { $cbExe = $cmd.Source }
}
if (-not $cbExe) { $cbExe = Join-Path $env:LOCALAPPDATA "codebuddy\bin\codebuddy.exe" }
if (-not (Test-Path $cbExe)) { Write-Error "CodeBuddy executable not found at $cbExe"; exit 1 }

# Prompt signature for precise trace matching (newlines/excess whitespace collapsed, first 60 chars)
$promptRaw = Get-Content -Raw -Encoding UTF8 $PromptFile
$promptSig = ($promptRaw -replace '\s+', ' ').Trim()
if ($promptSig.Length -gt 60) { $promptSig = $promptSig.Substring(0, 60) }

# 2. Account Selection & Quota Check
$availableAccounts = @("acc1")
foreach ($a in "acc2", "acc3") {
    if (Test-Path (Join-Path $accountProfiles[$a] ".codebuddy\app")) { $availableAccounts += $a }
}

$maxAttempts = if ($RetryOnStall) { 2 } else { 1 }
$excludeAccs = @()
$inflightLockDir = Join-Path (Split-Path -Parent $CreditsJson) "inflight_locks"
$inflightLockFile = $null

for ($attempt = 1; $attempt -le $maxAttempts; $attempt++) {

$cfg = Sync-AccountCredits -jsonPath $CreditsJson -availableAccs $availableAccounts
$poolAccounts = @($availableAccounts | Where-Object { $_ -notin $excludeAccs })
if (-not $poolAccounts) { $poolAccounts = $availableAccounts }

$selectedAcc = "acc1"
if ($Account -ne "auto" -and $attempt -eq 1) {
    if ($Account -notin $availableAccounts) {
        Write-Error "[dispatch_cb] SELECTED ACCOUNT NOT AVAILABLE: $Account (Path not found)"
        exit 1
    }
    $selectedAcc = $Account
} else {
    $selMutex = New-Object System.Threading.Mutex($false, "Global\AgyDispatchCreditsMutex")
    $hasSelMutex = $false
    try {
        $hasSelMutex = $selMutex.WaitOne(5000)
        if (-not (Test-Path $inflightLockDir)) { New-Item -ItemType Directory -Path $inflightLockDir -Force | Out-Null }
        $rawSel = [System.IO.File]::ReadAllText($CreditsJson, [System.Text.Encoding]::UTF8)
        $cfg = $rawSel | ConvertFrom-Json
        $lockCounts = Get-ActiveInflightLocks -LockDir $inflightLockDir -TrackedAccs $poolAccounts
        $minLockCount = ($poolAccounts | ForEach-Object { [int]$lockCounts[$_] } | Measure-Object -Minimum).Minimum
        $preferredAccs = @($poolAccounts | Where-Object { [int]$lockCounts[$_] -eq $minLockCount })
        if (-not $preferredAccs -or $preferredAccs.Count -eq 0) { $preferredAccs = @($poolAccounts) }

        if ($Model -like "deepseek*") {
            if ($cfg.mode -eq "equalize") {
                # 按 balance 降序（同分按 spent_today 升序）
                $selectedAcc = @($preferredAccs | Sort-Object @{Expression={ [double]$cfg.accounts.$_.balance }; Descending=$true}, @{Expression={ [double]$cfg.accounts.$_.spent_today }; Descending=$false})[0]
            } else {
                # daily_even: 按 spent_today 升序（同分按 balance 降序），优先选余额 > min_balance_block 的
                $candidates = $preferredAccs | Where-Object { [double]$cfg.accounts.$_.balance -gt [double]$cfg.min_balance_block }
                if (-not $candidates) { $candidates = $preferredAccs }
                $selectedAcc = @($candidates | Sort-Object @{Expression={ [double]$cfg.accounts.$_.spent_today }; Descending=$false}, @{Expression={ [double]$cfg.accounts.$_.balance }; Descending=$true})[0]
            }
        } elseif ($preferredAccs.Count -gt 1) {
            # Free (non-deepseek) models: spread load across least-locked accounts round-robin
            if (-not ($cfg.PSObject.Properties.Name -contains "free_rr_index")) {
                $cfg | Add-Member -NotePropertyName free_rr_index -NotePropertyValue 0 -Force
            }
            $idx = [int]$cfg.free_rr_index
            if ($idx -lt 0) { $idx = 0 }
            $selectedAcc = $preferredAccs[$idx % $preferredAccs.Count]
            $cfg.free_rr_index = ($idx + 1) % $preferredAccs.Count
            $utf8NoBomSel = New-Object System.Text.UTF8Encoding($false)
            [System.IO.File]::WriteAllText($CreditsJson, ($cfg | ConvertTo-Json -Depth 10), $utf8NoBomSel)
        } else {
            $selectedAcc = $preferredAccs[0]
        }
    } finally {
        if ($hasSelMutex) { $selMutex.ReleaseMutex() }
        $selMutex.Dispose()
    }
}

# Acquire inflight lock immediately after account selection
if (-not (Test-Path $inflightLockDir)) { New-Item -ItemType Directory -Path $inflightLockDir -Force | Out-Null }
$inflightLockFile = Join-Path $inflightLockDir ("{0}_{1}.lock" -f $selectedAcc, $PID)
[System.IO.File]::WriteAllText($inflightLockFile, ("{0}`n{1}`n{2}" -f $PID, $selectedAcc, (Get-Date).ToString("o")), (New-Object System.Text.UTF8Encoding($false)))

if ($Model -like "deepseek*") {
    $selBal = [double]$cfg.accounts.$selectedAcc.balance
    if ($selBal -le [double]$cfg.min_balance_block -and -not $Force) {
        if ($inflightLockFile -and (Test-Path -LiteralPath $inflightLockFile)) { Remove-Item -LiteralPath $inflightLockFile -Force -ErrorAction SilentlyContinue }
        $inflightLockFile = $null
        Write-Error "[dispatch_cb] BLOCKED: $selectedAcc balance=$selBal (<= $($cfg.min_balance_block))."
        exit 2
    }
}

# 3. Execution Setup
$selectedProfile = $accountProfiles[$selectedAcc]
$traceDir = Join-Path $selectedProfile ".codebuddy\traces"
$beforeTraces = if (Test-Path $traceDir) { Get-ChildItem $traceDir -Filter "trace_*.jsonl" -Recurse | Select-Object -ExpandProperty FullName } else { @() }

$startTime = Get-Date
$exitCode = 0
$timedOut = $false
$stalledOut = $false

# Build Arguments
$argsList = @("-p")
$argsList += "--model", $Model
$argsList += "--no-session-persistence"
$argsList += "--output-format", "json"
if ($Model -eq "deepseek-v4.1-flash") { $argsList += "--fallback-model", "hy4flash-free" }

$disallowed = "PowerShell,DeferExecuteTool,WebFetch"
if ($Mode -eq "acceptEdits") { $argsList += "--permission-mode", "acceptEdits" }
else { $argsList += "--permission-mode", "plan" }
$argsList += "--disallowedTools", $disallowed

foreach ($d in $AddDir) { if (Test-Path $d) { $argsList += "--add-dir", $d } }

# 4. Process Execution (thread-safe C# async collector to avoid PS runspace deadlock)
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

$collector = New-Object AgyProcCollector

$proc = New-Object System.Diagnostics.Process
$proc.StartInfo.FileName = $cbExe
# Escape arguments
$argsStr = ""
foreach ($a in $argsList) {
    if ($a -match '[\s"]') { $argsStr += " ""$($a.Replace('"', '\"'))""" }
    else { $argsStr += " $a" }
}
$proc.StartInfo.Arguments = $argsStr.Trim()
$proc.StartInfo.WorkingDirectory = $WorkDir
if ($selectedAcc -ne "acc1") {
    $proc.StartInfo.EnvironmentVariables["USERPROFILE"] = $selectedProfile
    $proc.StartInfo.EnvironmentVariables["HOME"] = $selectedProfile
}
$proc.StartInfo.UseShellExecute = $false
$proc.StartInfo.CreateNoWindow = $true
$proc.StartInfo.RedirectStandardInput = $true
$proc.StartInfo.RedirectStandardOutput = $true
$proc.StartInfo.RedirectStandardError = $true
$proc.StartInfo.StandardOutputEncoding = [System.Text.Encoding]::UTF8
$proc.StartInfo.StandardErrorEncoding = [System.Text.Encoding]::UTF8

$prevEap = $ErrorActionPreference
$ErrorActionPreference = "Continue"

try {
    $proc.Start() | Out-Null
    [AgyProcCollector]::Attach($proc, $collector)
    $proc.BeginOutputReadLine()
    $proc.BeginErrorReadLine()

    # Write UTF-8 prompt content without BOM to stdin
    $promptContent = Get-Content -Raw -Encoding UTF8 $PromptFile
    $utf8NoBomStdin = New-Object System.Text.UTF8Encoding($false)
    $sw = New-Object System.IO.StreamWriter($proc.StandardInput.BaseStream, $utf8NoBomStdin)
    $sw.Write($promptContent)
    $sw.Flush()
    $sw.Close()

    # Poll in 2s steps so local heartbeat and stall-kill can track real progress at 0 tokens
    $elapsedSec = 0
    $nextHeartbeat = $HeartbeatSec
    $probeStep = if ($StallTimeoutSec -gt 0 -and $StallTimeoutSec -lt 15) { $StallTimeoutSec } else { 15 }
    $nextActivityCheck = $probeStep
    $lastActivityTime = $startTime
    $lastOutLen = 0
    $lastErrLen = 0
    $lastTraceBytes = 0
    $lastCpuSec = 0.0

    while ($true) {
        if ($proc.WaitForExit(2000)) { break }

        $now = Get-Date
        $elapsedSec = [int](($now - $startTime).TotalSeconds)

        if ($TimeoutSec -gt 0 -and $elapsedSec -ge $TimeoutSec) {
            $timedOut = $true
            cmd /c "taskkill /T /F /PID $($proc.Id) >nul 2>&1"
            try { if (-not $proc.HasExited) { $proc.Kill() } } catch {}
            $exitCode = 124
            break
        }

        $needHb = ($HeartbeatSec -gt 0 -and $elapsedSec -ge $nextHeartbeat)
        $needProbe = $needHb -or ($StallTimeoutSec -gt 0 -and $elapsedSec -ge $nextActivityCheck)
        if ($needProbe) {
            $outLen = $collector.StdOut.Length
            $errLen = $collector.StdErr.Length
            $traceBytes = 0
            $traceAgeSec = -1
            if (Test-Path $traceDir) {
                $traceCandidates = @(Get-ChildItem -Path $traceDir -Filter "trace_*.jsonl" -Recurse -ErrorAction SilentlyContinue |
                               Where-Object { $_.LastWriteTime -gt $startTime.AddSeconds(-5) })
                $latestTrace = Select-MatchingTrace -Candidates $traceCandidates -PromptSig $promptSig
                if ($latestTrace) {
                    $traceBytes = $latestTrace.Length
                    $traceAgeSec = [int](($now - $latestTrace.LastWriteTime).TotalSeconds)
                }
            }

            if ($outLen -gt $lastOutLen -or $errLen -gt $lastErrLen -or $traceBytes -gt $lastTraceBytes) {
                $lastActivityTime = $now
            }

            $idleSec = [int](($now - $lastActivityTime).TotalSeconds)
            if ($StallTimeoutSec -gt 0 -and $idleSec -ge $StallTimeoutSec) {
                $stalledOut = $true
                Write-Host "[STALL_KILL $($elapsedSec)s/$($TimeoutSec)s] acc=$selectedAcc model=$Model idle=$($idleSec)s out=$($outLen)B trace=$($traceBytes)B -> taskkill"
                [Console]::Out.Flush()
                cmd /c "taskkill /T /F /PID $($proc.Id) >nul 2>&1"
                try { if (-not $proc.HasExited) { $proc.Kill() } } catch {}
                $exitCode = 125
                break
            }

            if ($needHb) {
                try { $cpuSec = [math]::Round($proc.TotalProcessorTime.TotalSeconds, 1) } catch { $cpuSec = -1 }
                $grew = ($outLen -gt $lastOutLen) -or ($errLen -gt $lastErrLen) -or ($traceBytes -gt $lastTraceBytes) -or ($cpuSec -gt $lastCpuSec)
                if ($grew -or ($traceAgeSec -ge 0 -and $traceAgeSec -lt $HeartbeatSec)) { $state = "active" } else { $state = "stalled" }

                Write-Host "[HEARTBEAT $($elapsedSec)s/$($TimeoutSec)s] acc=$selectedAcc model=$Model cpu=$($cpuSec)s out=$($outLen)B err=$($errLen)B trace=$($traceBytes)B state=$state"
                [Console]::Out.Flush()

                $nextHeartbeat += $HeartbeatSec
                $lastCpuSec = $cpuSec
            }

            $lastOutLen = $outLen
            $lastErrLen = $errLen
            $lastTraceBytes = $traceBytes
            $nextActivityCheck = $elapsedSec + $probeStep
        }
    }

    if (-not $timedOut -and -not $stalledOut) {
        $proc.WaitForExit() # Final flush
        $exitCode = $proc.ExitCode
    }
} catch {
    Write-Error "Execution failed: $_"
    $exitCode = 1
} finally {
    if ($inflightLockFile -and (Test-Path -LiteralPath $inflightLockFile)) {
        Remove-Item -LiteralPath $inflightLockFile -Force -ErrorAction SilentlyContinue
    }
    $inflightLockFile = $null
    $durSec = [math]::Round(((Get-Date) - $startTime).TotalSeconds, 1)
    $ErrorActionPreference = $prevEap

    # 5. Parsing & Credit Calculation
    $jsonObj = $null
    $isError = $false
    $resultText = ""
    $creditVal = $null
    $inTok = 0
    $cacheTok = 0
    $outTok = 0
    
    $rawText = $collector.StdOut + $collector.StdErr
    
    # Try parsing JSON
    $parsed = $null
    $arrStart = $rawText.IndexOf("[")
    $arrEnd = $rawText.LastIndexOf("]")
    if ($arrStart -ge 0 -and $arrEnd -gt $arrStart) {
        try { $parsed = $rawText.Substring($arrStart, $arrEnd - $arrStart + 1) | ConvertFrom-Json } catch {}
    }
    if (-not $parsed) {
        $objStart = $rawText.IndexOf("{")
        $objEnd = $rawText.LastIndexOf("}")
        if ($objStart -ge 0 -and $objEnd -gt $objStart) {
            try { $parsed = $rawText.Substring($objStart, $objEnd - $objStart + 1) | ConvertFrom-Json } catch {}
        }
    }

    $hasCredit = $false
    $creditSum = 0.0
    if ($parsed) {
        $items = if ($parsed -is [System.Array]) { $parsed } else { @($parsed) }
        foreach ($it in $items) {
            if ($it.providerData -and $it.providerData.rawUsage -and $it.providerData.rawUsage.credit -ne $null) {
                $creditSum += [double]$it.providerData.rawUsage.credit
                $hasCredit = $true
            }
            if ($it.credit -ne $null) { $creditSum += [double]$it.credit; $hasCredit = $true }
            if ($it.type -eq "result" -or ($null -ne $it.result -and -not $jsonObj)) { $jsonObj = $it }
        }
    }

    if ($jsonObj) {
        $isError = [bool]$jsonObj.is_error
        $resultText = $jsonObj.result
        if ($hasCredit) { $creditVal = $creditSum }
        elseif ($jsonObj.modelUsage) {
            foreach ($prop in $jsonObj.modelUsage.PSObject.Properties) {
                if ($prop.Value -and $prop.Value.credit -ne $null) { $creditVal = [double]$creditVal + [double]$prop.Value.credit }
            }
        }
        if ($jsonObj.usage) {
            $inTok = if ($jsonObj.usage.input_tokens) { [int64]$jsonObj.usage.input_tokens } else { 0 }
            $outTok = if ($jsonObj.usage.output_tokens) { [int64]$jsonObj.usage.output_tokens } else { 0 }
            $cacheTok = if ($jsonObj.usage.cache_read_input_tokens) { [int64]$jsonObj.usage.cache_read_input_tokens } else { 0 }
        }
    } else {
        $isError = ($exitCode -ne 0)
        $resultText = if ($rawText) { $rawText } else { "No output from CodeBuddy." }
    }

    $authExpired = ((-not $jsonObj -or $jsonObj.is_error) -and ($rawText -match '401\s+Authentication required'))
    if ($authExpired) {
        $isError = $true
        if ($exitCode -eq 0) { $exitCode = 401 }
        $reloginHint = if ($selectedAcc -eq "acc1") { "codebuddy.exe -> /login" } else { "$(Join-Path $env:USERPROFILE ".codebuddy_profiles\login_$selectedAcc.bat") -> /login" }
        Write-Host "[AUTH_EXPIRED] $selectedAcc returned 401 Authentication required. Re-login via: $reloginHint"
    }

    $creditStr = "N/A"
    if ($Model -like "*free*") {
        $creditVal = 0.0
        $creditStr = "0.00"
    } elseif ($creditVal -ne $null) {
        $creditStr = "{0:F2}" -f [double]$creditVal
    } else {
        # Trace claim from new files
        if (Test-Path $traceDir) {
            $newTraceCandidates = @(Get-ChildItem -Path $traceDir -Filter "trace_*.jsonl" -Recurse |
                           Where-Object { $_.FullName -notin $beforeTraces -and $_.LastWriteTime -gt $startTime.AddSeconds(-5) })
            $newestTrace = Select-MatchingTrace -Candidates $newTraceCandidates -PromptSig $promptSig
            if ($newestTrace) {
                $promptSum = [int64]0; $cachedSum = [int64]0; $outSum = [int64]0
                try {
                    Get-Content -Encoding UTF8 $newestTrace.FullName | ForEach-Object {
                        try {
                            $entry = $_ | ConvertFrom-Json
                            if ($entry.type -eq "span_end" -and $entry.span -and $entry.span.type -eq "generation") {
                                $to = $entry.span.toolOutput
                                if ($to -and $to.StartsWith("[")) {
                                    $arr = $to | ConvertFrom-Json
                                    foreach ($item in $arr) {
                                        if ($item.usage) {
                                            $promptSum += [int64]$item.usage.prompt_tokens
                                            $outSum += [int64]$item.usage.completion_tokens
                                            if ($item.usage.prompt_tokens_details -and $item.usage.prompt_tokens_details.cached_tokens) {
                                                $cachedSum += [int64]$item.usage.prompt_tokens_details.cached_tokens
                                            }
                                        }
                                    }
                                }
                            }
                        } catch {}
                    }
                } catch {}
                if ($promptSum -gt 0 -or $outSum -gt 0) {
                    $uncachedSum = [Math]::Max([int64]0, $promptSum - $cachedSum)
                    $est = ($uncachedSum / 1000.0 * 0.03372) + ($cachedSum / 1000.0 * 0.003372) + ($outSum / 1000.0 * 0.09)
                    $creditStr = "est_credit≈{0:F2}" -f $est
                    if ($inTok -eq 0) { $inTok = $promptSum }
                    if ($cacheTok -eq 0) { $cacheTok = $cachedSum }
                    if ($outTok -eq 0) { $outTok = $outSum }
                }
            }
        }
    }

    # 6. CSV Logging with Mutex
    if (-not $NoLog) {
        $mutex = New-Object System.Threading.Mutex($false, "Global\AgyDispatchLogCsvMutex")
        $hasMutex = $false
        try {
            $hasMutex = $mutex.WaitOne(5000)
            $utf8NoBom = New-Object System.Text.UTF8Encoding($false)
            if (-not (Test-Path $LogCsv)) {
                [System.IO.File]::WriteAllText($LogCsv, "date,project,task_type,model,status,retries,notes`n", $utf8NoBom)
            } else {
                $fileInfo = Get-Item $LogCsv
                if ($fileInfo.Length -gt 0) {
                    $stream = [System.IO.File]::Open($LogCsv, 'Open', 'ReadWrite')
                    $stream.Seek(-1, 'End') | Out-Null
                    $lastByte = $stream.ReadByte()
                    if ($lastByte -ne 0x0A -and $lastByte -ne 0x0D) {
                        $stream.Write([byte[]]@(0x0A), 0, 1)
                    }
                    $stream.Close()
                }
            }
            $statusLog = if ($stalledOut) { "stalled" } elseif ($timedOut) { "timeout" } elseif ($exitCode -eq 0 -and -not $isError) { "ok" } else { "error" }
            $timestamp = (Get-Date).ToString("yyyy-MM-ddTHH:mm:ss+08:00")
            $logLine = "{0},{1},{2},{3},{4},0,""acc={5}; {6}; dur={7}s; in={8}(cache={9}); out={10}""`n" -f $timestamp, $Project, $TaskType, $Model, $statusLog, $selectedAcc, $creditStr, $durSec, $inTok, $cacheTok, $outTok
            [System.IO.File]::AppendAllText($LogCsv, $logLine, $utf8NoBom)
        } catch {
            Write-Warning "Logging to CSV failed: $_"
        } finally {
            if ($hasMutex) { $mutex.ReleaseMutex() }
        }
    }

    # Clean up process
    try { if ($proc) { $proc.Dispose() } } catch {}

    # 7. Update Account Credits Ledger (under Mutex)
    $usedCredit = 0.0
    if ($Model -notlike "*free*") {
        if ($creditVal -ne $null) { $usedCredit = [double]$creditVal }
        elseif ($creditStr -match '([\d.]+)') { $usedCredit = [double]$matches[1] }
    }

    $newBal = [double]$cfg.accounts.$selectedAcc.balance
    $newSpent = [double]$cfg.accounts.$selectedAcc.spent_today
    $modeFinal = $cfg.mode

    if ($usedCredit -gt 0 -and -not $NoLog -and (Test-Path $CreditsJson)) {
        $cMutex = New-Object System.Threading.Mutex($false, "Global\AgyDispatchCreditsMutex")
        $hasCMutex = $false
        try {
            $hasCMutex = $cMutex.WaitOne(5000)
            $utf8NoBom = New-Object System.Text.UTF8Encoding($false)
            $latestCfg = [System.IO.File]::ReadAllText($CreditsJson, $utf8NoBom) | ConvertFrom-Json
            $accObj = $latestCfg.accounts.$selectedAcc
            $accObj.balance = [math]::Round([math]::Max(0.0, [double]$accObj.balance - $usedCredit), 2)
            $accObj.spent_today = [math]::Round([double]$accObj.spent_today + $usedCredit, 2)
            $accObj.last_spent_date = (Get-Date).ToString("yyyy-MM-dd")

            if ($latestCfg.mode -eq "equalize") {
                $bals = @($availableAccounts | ForEach-Object { [double]$latestCfg.accounts.$_.balance })
                if ($bals.Count -gt 1) {
                    $mStats = $bals | Measure-Object -Maximum -Minimum
                    if (($mStats.Maximum - $mStats.Minimum) -le [double]$latestCfg.equalize_threshold) {
                        $latestCfg.mode = "daily_even"
                    }
                }
            }
            [System.IO.File]::WriteAllText($CreditsJson, ($latestCfg | ConvertTo-Json -Depth 6), $utf8NoBom)
            $cfg = $latestCfg
            $newBal = $accObj.balance
            $newSpent = $accObj.spent_today
            $modeFinal = $latestCfg.mode
        } catch {
            Write-Warning "Failed to update credits ledger: $_"
        } finally {
            if ($hasCMutex) { try { $cMutex.ReleaseMutex() } catch {} }
            $cMutex.Dispose()
        }
    }

    $poolSpentToday = 0.0
    foreach ($aName in $accountProfiles.Keys) {
        if ($cfg.accounts.$aName) { $poolSpentToday += [double]$cfg.accounts.$aName.spent_today }
    }
    $poolSpentToday = [math]::Round($poolSpentToday, 2)

    # Final Summary Output
    $statusFinal = if ($stalledOut) { "stalled" } elseif ($timedOut) { "timeout" } elseif ($exitCode -eq 0 -and -not $isError) { "ok" } else { "error" }
    Write-Host "[dispatch_cb] status=$statusFinal acc=$selectedAcc mode=$modeFinal model=$Model dur=$($durSec)s credit=$creditStr bal=$newBal acc_today=$newSpent pool_today=$poolSpentToday/300 in=$inTok cache=$cacheTok out=$outTok"
    Write-Output $resultText
}

if ($stalledOut -and $RetryOnStall -and $attempt -lt $maxAttempts) {
    $excludeAccs += $selectedAcc
    if ($Model -like "*free*") {
        Write-Host "[RETRY_ON_STALL] free model stalled on $selectedAcc -> upgrading to deepseek-v4.1-flash"
        $Model = "deepseek-v4.1-flash"
    } elseif ($Model -like "deepseek*" -and -not [string]::IsNullOrWhiteSpace($StallFallbackModel)) {
        Write-Host "[RETRY_ON_STALL] deepseek stalled on $selectedAcc -> fallback to $StallFallbackModel"
        $Model = $StallFallbackModel
    } else {
        Write-Host "[RETRY_ON_STALL] $Model stalled on $selectedAcc -> switching account"
    }
    continue
}
break
}

exit $exitCode
