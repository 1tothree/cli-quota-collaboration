<div align="center">

# cli-quota-collaboration

**Always-On Quota-Saving Workflow: Main Coding Agent + Local Free Coding CLI · v2.0**

[简体中文](./README.md) · [English](./README.en.md) · [One-Click Setup](./SETUP_PROMPT.md) · [Release Notes](./RELEASE_NOTES.md) · [Case Study](./docs/CASE_STUDY_V2.md)

<img src="./assets/hero.jpg" alt="Main agent and local CLI collaboration" width="460" />

*"Delegate the heavy lifting to the free local CLI—keep your premium main model focused on architecture, debugging, and final review."*

</div>

---

## What's New in v2.0?

v1.0 answered "how to offload heavy work to a free CLI." v2.0 answers three sharper questions: **what to offload, which tier to route it to, and how much quota it actually saved.**

- **2×2 decision matrix**: dependency × output-size quadrants plus quantified thresholds let you decide *delegate or do it yourself* in 30 seconds.
- **L0–L4 routing**: zero-token direct answer → free model → low-cost model → strong-model CLI → main agent, matched by cost with no tier skipping.
- **Context & memory budget**: a thin global ruleset (≤2.5 KB), a state file (≤80 lines), and proactive `/compact` thresholds to plug the hidden "context bloat" leak.
- **Cost accounting & audit**: `est_credit` bookkeeping plus `audit_transcripts.py` to summarize token usage, model distribution, and top sessions—so savings become measurable.

---

## Why This Project?

In daily AI-assisted development, a huge chunk of your premium quota is burned on **long log triage, unit test generation, repetitive styling/copy edits, standalone utility scripts, and daily reports**—tasks that do not require frontier-level reasoning.

`cli-quota-collaboration` provides a **battle-tested, privacy-sanitized, drop-in workflow** that splits work cleanly between two tiers:

- **Main Agent (Antigravity / Codex)**: Requirements breakdown, architecture & cross-module refactoring, browser/MCP/vision tasks, and **tiered diff review**.
- **Local Free/Low-Cost CLI (e.g. CodeBuddy CLI)**: Self-contained coding tasks (1–2 files), unit tests, docs, log summarization, and standalone scripts.

---

## Key Features

- **Always-On Delegation**: Every task starts by offloading lightweight, well-scoped subtasks instead of waiting until quota is nearly exhausted.
- **2×2 Matrix + Thresholds**: Explicit cutoffs on file count, reference lines, output lines, and command output lines—no guesswork.
- **L0–L4 Model Routing**: Small tasks never waste a strong model; complex tasks never get forced onto a free one; failures escalate to the main agent.
- **Context Budget Management**:
  - Global rules keep only routing and redlines, trimmed to **≤2.5 KB**; details are read on demand from the Skill.
  - Each repo maintains a **≤80-line** `PROJECT_STATE.md`, read first instead of replaying long history.
  - Light tidy every **5–8 turns**; `/compact` at **12–15 turns** or **>60%** context usage.
- **Production-Tested Safeguards**:
  - **Windows PowerShell quoting fix**: write long prompts to a temp file and pipe via stdin.
  - **Exact reference path injection**: eliminates blind CLI file-hunting loops.
  - **Pre-edit checkpoints & redlines**: require a clean `git status` before `acceptEdits`; forbid deleting directories, `git push`, `reset --hard`, or touching secrets/caches.
  - **2-retry fallback & tiered review**: cap retries at 2, then hand back to the main agent; review `git diff --stat` and tests first.

---

## Real-World Results

v2.0 is grounded in a **22-working-day** retrospective across four project types (see [docs/CASE_STUDY_V2.md](./docs/CASE_STUDY_V2.md)):

| Stage | Observed Result |
| :--- | :--- |
| v1.0 baseline | **30%–40%** main-model quota saved |
| Main leaks | Context bloat, decision churn, no cost accounting |
| v2.0 target | **60%–70%** savings at equal workload, first-pass success ≥90% |
| Biggest win | Eliminating long-context snowballing (>300K–400K peak) & offloading inline scripts/batch docs |

> All project names, paths, and hosts are sanitized.

---

## 30-Second Quick Start

### Option 1: Drop `SETUP_PROMPT.md` into Antigravity or Codex (Recommended)

1. Ensure at least one local coding CLI (such as [CodeBuddy CLI](https://www.codebuddy.ai/)) is installed and signed in.
2. Paste or attach **[SETUP_PROMPT.md](./SETUP_PROMPT.md)** directly into **Antigravity** or **Codex**.
3. Your agent auto-detects the CLI, installs `SKILL.md`, writes the thin global rules, initializes `PROJECT_STATE.md`, and runs a smoke test.

### Option 2: Manual Installation

- **Skill**: copy `SKILL.md` to `~/.gemini/config/skills/cli-quota-collaboration/SKILL.md` (Codex: `~/.codex/skills/`).
- **Global rules**: append `templates/GLOBAL_MEMORY_THIN.md` to `~/.gemini/GEMINI.md` or `~/.codex/AGENTS.md`.
- **Project state**: copy `templates/PROJECT_STATE.template.md` to your repo root as `PROJECT_STATE.md`.

---

## Repository Structure

```text
cli-quota-collaboration/
├── assets/
│   └── hero.jpg                     # Hero illustration
├── docs/
│   └── CASE_STUDY_V2.md             # v2.0 case study & data breakdown
├── scripts/
│   └── audit_transcripts.py         # Transcript token / tool-call audit
├── templates/
│   ├── GLOBAL_MEMORY_THIN.md        # Thin global rules (≤2.5 KB)
│   ├── PROJECT_STATE.template.md    # Project state template (≤80 lines)
│   ├── CLI_PROJECT_RULES.md         # Per-repo rules template
│   └── dispatch_log.csv             # Dispatch tracking log template
├── README.md                        # Chinese release page
├── README.en.md                     # English release page
├── RELEASE_NOTES.md                 # Release notes
├── SETUP_PROMPT.md                  # One-click setup prompt
├── SKILL.md                         # Skill specification (v2.0, sanitized)
├── LICENSE                          # MIT
└── .gitignore
```

---

## License

[MIT](./LICENSE)
