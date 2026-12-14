<div align="center">

# cli-quota-collaboration

**Always-On Quota-Saving Workflow: Main Coding Agent + Four-Route Efficiency-First CLI Cluster · v4.0.0**

[简体中文](./README.md) · [English](./README.en.md) · [One-Click Setup](./SETUP_PROMPT.md) · [Release Notes](./RELEASE_NOTES.md) · [Case Study](./docs/CASE_STUDY_V2.md)

<img src="./assets/hero.jpg" alt="Main agent and local CLI collaboration" width="460" />

*"Keep the main model on architecture, decomposition, and final review—let the four-route cluster handle the heavy lifting."*

</div>

---

## What's New in v4.0.0?

v2.0 delivered full-lifecycle quota governance. v4.0.0 upgrades the execution side to a **four-route efficiency-first cluster (3× CodeBuddy + 1× Gemini read-only sidecar)**, adding stall protection, concurrency risk controls, and multi-account balancing so delegation is faster, safer, and observable in production.

### Four-Route Efficiency-First Cluster

| Route | Role | Configuration & Scope |
| :--- | :--- | :--- |
| **CodeBuddy × 3 (`acc1`/`acc2`/`acc3`)** | Primary for coding, Chinese long-form, HTML, and medium/short scripts | `deepseek-v4.1-flash` main pool: `100` credits/account/day, `300`/day total across three accounts; two-stage dynamic balancing via `equalize` → `daily_even`, hard block at `<=5` credits on any single account. `hy4flash-free` (0 credits) round-robins across all three accounts under `-Account auto`. |
| **Gemini CLI (`account` mode)** | Read-only sidecar expert (off the critical path) | Independent daily quota; `-Mode plan` for read-only review / architecture assessment / OSS analysis (default `60s`), `-Mode auto_edit` only for async side-path write supplements (default `120s`). On failure/timeout, the tail of `stderr` is summarized into the ledger `notes`. |

> Daily-pool drift policy: at `<60/100` each route plays to its strength; at `60~84/100` DeepSeek contracts to core Chinese long-form and complex HTML while the balanced pool takes the rest; at `>=85/100` or `<=5` on one account, large DeepSeek jobs stop and the dual-free pool (hy4flash-free write + Gemini read-only review) takes over—never fall back to the main model.

### Core Upgrades from v2 to v4

- **Single-file anchor `≤50`-line direct output**: high-logic, short-output tasks that edit a single file at a precise anchor in `≤50` lines are answered directly by the main model with an ultra-concise reply; anything larger still follows the 2×2 matrix.
- **60s heartbeat / 90s stall early-kill / `401` early-stop**: `dispatch_cb.ps1` embeds C# async process capture plus a `-HeartbeatSec 60` local heartbeat (prints `[HEARTBEAT]` every 60s with `active`/`stalled` detection, 0 tokens); `-StallTimeoutSec 90` kills stalled jobs early and `-RetryOnStall` (enabled by default) re-dispatches once on another account, escalating a free-pool failure directly to `deepseek-v4.1-flash`; on `401 Authentication required` it exits immediately (`exit 401`) and prompts the matching account to `/login`. Also includes `-TimeoutSec 180` hard timeout (explicit `240` for large jobs) and `finally` ledger accounting.
- **Mutex three-account balancing**: `account_credits.json` maintains the credit ledger for all three accounts; `equalize` → `daily_even` balancing plus a mutex lock prevents over-spend, duplicate entries, and drift; any account at `<=5` credits is hard-blocked and the free model is hard-zeroed.
- **Same-IP concurrency risk control & 401 re-login**: keep daily concurrency within **2–3 routes** and never hot-loop retries; for important projects or high-budget work, prefer regular scheduling on `acc1`, and fall back to `acc1` immediately on `429` or abnormal risk signals. Tokens expire roughly every **3 days** (`401` is normal expiry, not a ban); follow the script prompt to run `codebuddy.exe` or the login script for the matching account and `/login`.
- **`80k / 120k / 150k` context ladder**: at **80k** do a light tidy and update `PROJECT_STATE.md`; at **120k** run `/compact` and persist key decisions; at **150k** export a `≤80`-line state file and start a fresh window to avoid long-context snowballing.

---

## Why This Project?

In daily AI-assisted development, a huge chunk of premium quota is burned on **long log triage, unit test generation, repetitive styling/copy edits, standalone utility scripts, and daily reports**—tasks that do not require frontier-level reasoning.

`cli-quota-collaboration` provides a **battle-tested, privacy-sanitized, drop-in workflow** for pairing a primary agent with an execution cluster:

- **Main Agent (Antigravity / Codex)**: requirements breakdown, architecture, cross-module refactoring, browser/MCP/vision tasks, and **tiered diff review**; only directly answers precise `≤50`-line anchor edits.
- **Execution Cluster (3× CodeBuddy + 1× Gemini sidecar)**: the balanced CodeBuddy pool handles coding, Chinese content, HTML, medium/short scripts, and batch mechanical edits; the Gemini sidecar focuses on read-only review, architecture assessment, and OSS analysis without blocking the critical path.

---

## Key Features

- **Always-On Delegation**: every turn runs the 2×2 gate and L0–L4 pool dispatch, instead of waiting until quota is nearly exhausted.
- **2×2 Matrix + `≤50`-line Direct-Output Exemption**: explicit thresholds on file count, reference lines, output lines, and command output lines; high-logic single-file anchors within `≤50` lines go direct.
- **L0–L4 Model Routing**:
  - **L0**: built-in tools / local Python·PS1·regex (0 tokens).
  - **L1**: `hy4flash-free` (0 credits), round-robins across three accounts with `-Account auto`.
  - **L2**: `deepseek-v4.1-flash` (balanced three-account pool, primary coding & long-form).
  - **L3**: `gemini-3-flash-preview` (read-only sidecar expert, non-blocking).
  - **L4**: main model (architecture decisions, browser/MCP/vision, final review, failure fallback).
- **Stall Observability**: `60s` local heartbeat checks `cpu` and `trace_*.jsonl` (stays alive even while `stdout` is buffered), `90s` stall early-kill, `-RetryOnStall` account failover, `401` early-stop with re-login prompt, and automatic `failed` / timeout digest into the ledger.
- **Multi-Account Balancing & Risk Control**: `account_credits.json` ledger + mutex lock + `equalize`/`daily_even` dynamic balancing + same-IP concurrency cap of `2–3` + `429` fallback to a single account.
- **Context Ladder Governance**: `80k` tidy → `120k` `/compact` → `150k` new window; thin global rules at **≤2.5 KB**, and a **≤80-line** `PROJECT_STATE.md` per repo.
- **Production-Tested Safeguards**:
  - **Windows PowerShell quoting fix**: write long prompts to a file and pass via `-PromptFile` or stdin.
  - **Exact reference path injection**: precise paths and line numbers cut blind CLI file hunting.
  - **Pre-edit checkpoints & redlines**: require clean `git status` or a backup before `acceptEdits`; forbid deleting directories, `git push`, `reset --hard`, or touching secrets/runtime caches.
  - **2-retry fallback & tiered review**: cap retries at 2; check `git diff --stat` and tests first, then inspect only core logic diffs.

---

## Real-World Results

v2.0 is grounded in a sanitized retrospective across high-frequency multi-project development (see [docs/CASE_STUDY_V2.md](./docs/CASE_STUDY_V2.md)); v4.0.0 layers the four-route cluster and stall controls on top:

| Stage | Observed Result |
| :--- | :--- |
| v1.0 baseline | **30%–40%** of weekly main-model quota still consumed on heavy days |
| Main leaks | Context bloat (peaks of 300K–400K+), inline terminal scripts, stale multi-day windows |
| v2.0 target | **60%–70%** additional savings at equal workload, first-pass success ≥90% |
| v4.0.0 gain | Four-route parallelism + `≤50`-line direct output + 90s stall early-kill + Mutex three-account balancing, sharply fewer stuck long-tail jobs |

> All project names, paths, hosts, and account identifiers are sanitized.

---

## 30-Second Quick Start

### Option 1: Drop `SETUP_PROMPT.md` into Antigravity or Codex (Recommended)

1. Ensure at least one local coding CLI is installed and signed in (for example [CodeBuddy CLI](https://www.codebuddy.ai/); Gemini CLI is optional as the read-only sidecar).
2. Paste or attach **[SETUP_PROMPT.md](./SETUP_PROMPT.md)** directly into **Antigravity** or **Codex**.
3. Your agent auto-detects the CLI, installs v4.0.0 `SKILL.md`, copies `scripts/*.ps1` and `templates/*`, initializes `account_credits.json`, and runs a 0-credit smoke test.

### Option 2: Manual Installation

- **Skill**: copy `SKILL.md` to `~/.gemini/config/skills/cli-quota-collaboration/SKILL.md` (Codex: `~/.codex/skills/`).
- **Scripts**: copy `scripts/dispatch_cb.ps1`, `scripts/dispatch_gemini.ps1`, and `scripts/audit_dispatch.py` to `<WORKSPACE>/scripts/`.
- **Templates**: follow the notes in `templates/`; append `templates/GLOBAL_MEMORY_THIN.md` to `~/.gemini/GEMINI.md` or `~/.codex/AGENTS.md`; copy `templates/PROJECT_STATE.template.md` to your repo root as `PROJECT_STATE.md`.
- **Credits ledger**: initialize `<WORKSPACE>/account_credits.json` from `templates/account_credits.example.json` (three accounts at `100`/day each, `300`/day total, hard block at `<=5`), storing only sanitized slots `acc1`/`acc2`/`acc3`; see `templates/login_profile.example.bat` for isolated multi-account login.
- **Smoke test**: run a read-only smoke with `-Model hy4flash-free` (0 credits) and confirm it returns JSON without consuming credits.

---

## Repository Structure

```text
cli-quota-collaboration/
├── assets/
│   └── hero.jpg                         # Hero illustration
├── docs/
│   └── CASE_STUDY_V2.md                 # v2.0 case study & data breakdown
├── scripts/
│   ├── dispatch_cb.ps1                  # CodeBuddy entry: heartbeat / stall kill / 401 early-stop / balancing
│   ├── dispatch_gemini.ps1              # Gemini sidecar entry: plan 60s / auto_edit 120s / stderr digest
│   ├── audit_dispatch.py                # 0-token dispatch ledger reconciliation & pool health audit
│   └── audit_transcripts.py             # Transcript token / tool-call audit
├── templates/
│   ├── GLOBAL_MEMORY_THIN.md            # Thin global rules (≤2.5 KB)
│   ├── PROJECT_STATE.template.md        # Project state template (≤80 lines)
│   ├── CLI_PROJECT_RULES.md             # Per-repo rules template (CODEBUDDY.md / AGENTS.md)
│   ├── dispatch_log.csv                 # Dispatch tracking log template
│   ├── account_credits.example.json     # Three-account credits ledger init example (equalize / daily_even)
│   ├── login_profile.example.bat        # Multi-account login isolation example (ASCII + CRLF)
│   └── PROMPT_TEMPLATE.md               # v4 6-part dispatch template (whitelist/blacklist/acceptance)
├── README.md                            # Chinese release page
├── README.en.md                         # English release page
├── RELEASE_NOTES.md                     # Release notes
├── SETUP_PROMPT.md                      # One-click setup prompt
├── SKILL.md                             # Skill specification (v4.0.0, sanitized)
├── LICENSE                              # MIT
└── .gitignore
```

---

## License

[MIT](./LICENSE)
