# v4.0.1 — 晚高峰降级、并发去重与派单粒度红线（2026-12-16）

## 中文说明

v4.0.1 在 v4.0.0 四路集群之上补齐三条协同新规则，并增强派单体检：

- **晚高峰 `stalled` 自动降级**：20:00~22:30 期间 `deepseek-v4.1-flash` 卡死一次即切 `hy4flash-free` 免费池，或启用 `-RetryOnStall` 自动换号降级，不为单号额度反复重试。
- **并发在途锁与 Trace 精准匹配**：`dispatch_cb.ps1` 以 `inflight_locks` 防止同号任务扎堆，按 `trace_start` 提示词特征认领对应 trace，避免并发重复派单与重复扣费。
- **单笔派单粒度红线**：单次写盘建议 ≤2 个文件或预估输出 ≤15k tokens，大体积任务拆小单并发，规避长尾超时。
- **体检增强**：`audit_dispatch.py` 增加真实失败率与疑似重复计费 Trace 的聚类核对，便于对账幽灵单与并发重复扣费。

## English

v4.0.1 adds three collaboration rules on top of v4.0.0 — evening-peak `stalled` downgrade, in-flight locks with `trace_start` matching to prevent duplicate billing, and a per-dispatch granularity cap (≤2 files / ≤15k tokens) — plus stronger real-failure-rate and duplicate-charge checks in `audit_dispatch.py`.

---

# v4.0.0 — 四路效率优先集群与防假死升级

## 中文说明

v4.0.0 将 **cli-quota-collaboration** 升级为 **四路效率优先集群（3× CodeBuddy + 1× Gemini 旁路只读）** 版本：在 v2.0 全流程额度治理之上，补齐多账号均衡、防假死早杀、并发风控与上下文阶梯，并完成全仓库脱敏整理。

### 新增脚本

- **`scripts/dispatch_cb.ps1`**：CodeBuddy 统一入口。默认 `-TimeoutSec 180`（大单可显式 `240`）、`-HeartbeatSec 60` 本地 0-Token 心跳、`-StallTimeoutSec 90` 假死早杀、`-RetryOnStall`（默认开启）假死自动换号重派 1 次且免费池失败升级 `deepseek-v4.1-flash`；命中 `401` 直接早停（`exit 401`）并提示对应账号续登；内置 C# 异步进程采集、`finally` 保底记账、免费模型硬归零、单号 `<=5` 积分硬拦截与 Mutex 互斥锁。
- **`scripts/dispatch_gemini.ps1`**：Gemini CLI 旁路只读入口（`account` 模式）。`-Mode plan` 默认 `60s`（只读审查 / 架构评估 / 开源分析），`-Mode auto_edit` 默认 `120s`（仅旁路异步补充，不占关键阻塞路径）；失败或超时自动过滤并提取 `stderr` 末尾可读摘要写入台账 `notes`；并发上限与错峰节流防 5RPM 限流。
- **`scripts/audit_dispatch.py`**：派单台账 0-Token 自动对账脚本，定期核查幽灵单、各账号积分消耗与各执行池健康度。

### 机制升级

- **四路效率优先集群**：CodeBuddy 三号均衡池（`acc1`/`acc2`/`acc3`）承接编码、中文、HTML 与中短脚本；`deepseek-v4.1-flash` 单号 `100`/日、总池 `300`/日，经 `equalize` 削峰 → `daily_even` 日均分两阶段动态均衡；`hy4flash-free`（0 积分）在 `-Account auto` 下跨三号轮询。Gemini 旁路只读（`gemini-3-flash-preview`）独立日配额、不占关键路径。支持日额水位动态漂移与双免池接管。
- **`≤50` 行直出**：高逻辑 + 短输出且为单文件锚点精确改动的任务（`≤50` 行）由主模型直接输出并保持极简回复。
- **60s 心跳 / 90s 假死早杀 / `401` 早停**：心跳同时巡检 `cpu` 与 `trace_*.jsonl`，解决 CLI 缓冲 `stdout`（`out=0B`）期间的判活问题；`401 Authentication required` 属 Token 约 3 天周期过期，脚本早停并给出对应账号重新 `/login` 指引。
- **Mutex 三号均衡**：统一维护 `account_credits.json` 账本，互斥锁避免并发超扣与重复记账，单号 `<=5` 硬拦截。
- **同 IP 并发风控与 401 续登**：并发控制在 `2~3` 路以内，禁高频死循环重试；重要项目优先 `acc1`，遇 `429` 或异常风控立即退回单号。
- **`80k / 120k / 150k` 上下文阶梯**：`80k` 轻量整理并更新 `PROJECT_STATE.md`，`120k` 执行 `/compact` 并落盘决策，`150k` 导出状态档后换新窗。
- **多账号隔离实践**：登录脚本保持纯 ASCII + CRLF，子进程仅局部覆写 `USERPROFILE` 与 `HOME`，不覆写 `APPDATA`/`LOCALAPPDATA`，避免扫码登录假死与串目录。

### 新增模板

- **`templates/account_credits.example.json`**：三号积分账本初始化示例（`equalize` / `daily_even`、单号 `100`/日与 `<=5` 拦截阈值）。
- **`templates/PROMPT_TEMPLATE.md`**：v4 标准 6 段派单模板（目标与精确路径、白名单、黑名单、验收命令、输出格式与记账口径）。
- **`templates/login_profile.example.bat`**：多账号登录隔离示例（纯 ASCII + CRLF，仅局部覆写 `USERPROFILE`/`HOME`）。

### 脱敏范围

- 全部文档、脚本入口说明与模板已移除个人本机路径、个人用户名、本机代理端口、真实账号余额、私有项目与业务名称。
- 统一使用 `<WORKSPACE>`、`<STATE_DIR>`、`<CLI_BIN>`、`<MODEL>`、`~/.gemini/`、`~/.codex/`、`acc1`/`acc2`/`acc3` 等占位符；积分仅保留额度规则与阈值口径，不含任何真实余额。

### 兼容性

- 与 v2.0.0 / v1.0.0 派单日志表头兼容；`dispatch_cb.ps1` 自动折算 `credit` 写入 `codebuddy_dispatch_log.csv`，不重复追加。
- `SETUP_PROMPT.md` 与 `README.md` / `README.en.md` 同步升级到 v4.0.0 接入流程。

---

## English

v4.0.0 upgrades **cli-quota-collaboration** to a **four-route efficiency-first cluster (3× CodeBuddy + 1× Gemini read-only sidecar)**, layering multi-account balancing, stall early-kill, concurrency risk controls, and a context ladder on top of v2.0 governance, with full-repo sanitization.

### Added Scripts

- **`scripts/dispatch_cb.ps1`**: unified CodeBuddy entry with `-TimeoutSec 180` default (explicit `240` for large jobs), `-HeartbeatSec 60` 0-token local heartbeat, `-StallTimeoutSec 90` stall early-kill, and `-RetryOnStall` (on by default: re-dispatch once on another account, escalating free-pool failures to `deepseek-v4.1-flash`); exits immediately on `401` (`exit 401`) with re-login guidance; includes C# async process capture, `finally` ledger accounting, free-model zeroing, hard block at `<=5` credits, and a mutex lock.
- **`scripts/dispatch_gemini.ps1`**: Gemini CLI read-only sidecar entry (`account` mode). `-Mode plan` defaults to `60s` (read-only review / architecture assessment / OSS analysis), `-Mode auto_edit` defaults to `120s` (async side-path only); on failure/timeout it extracts a readable `stderr` tail into ledger `notes`; concurrency and stagger limits guard against 5RPM throttling.
- **`scripts/audit_dispatch.py`**: 0-token dispatch ledger reconciliation for ghost jobs, per-account credit usage, and pool health.

### Mechanism Upgrades

- **Four-route efficiency-first cluster**: balanced CodeBuddy pool (`acc1`/`acc2`/`acc3`) for coding, Chinese content, HTML, and medium/short scripts; `deepseek-v4.1-flash` at `100`/account/day (`300`/day total) with two-stage `equalize` → `daily_even` balancing; `hy4flash-free` (0 credits) round-robins across accounts under `-Account auto`. Gemini sidecar (`gemini-3-flash-preview`) has an independent daily quota and never blocks the critical path. Supports daily-pool drift and dual-free takeover.
- **`≤50`-line direct output**: high-logic short tasks on a single-file precise anchor in `≤50` lines are answered directly by the main model.
- **60s heartbeat / 90s stall early-kill / `401` early-stop**: heartbeat inspects both `cpu` and `trace_*.jsonl` to detect liveness while `stdout` is buffered (`out=0B`); `401 Authentication required` is normal ~3-day token expiry, so the script stops early and prints per-account `/login` guidance.
- **Mutex three-account balancing**: a unified `account_credits.json` ledger plus mutex lock prevents concurrent overspend and duplicate records; any account at `<=5` credits is hard-blocked.
- **Same-IP concurrency risk control & 401 re-login**: keep concurrency within `2–3` routes, no hot-loop retries; prefer `acc1` for important projects, fall back to a single account on `429` or abnormal risk signals.
- **`80k / 120k / 150k` context ladder**: `80k` light tidy and `PROJECT_STATE.md` update, `120k` `/compact` with key decisions persisted, `150k` export state and start a fresh window.
- **Multi-account isolation practices**: login scripts stay pure ASCII + CRLF; child processes override only `USERPROFILE` and `HOME`, never `APPDATA`/`LOCALAPPDATA`, avoiding QR-login hangs and profile cross-talk.

### Added Templates

- **`templates/account_credits.example.json`**: three-account credits ledger initialization example (`equalize` / `daily_even`, `100`/day per account, `<=5` hard-block threshold).
- **`templates/PROMPT_TEMPLATE.md`**: v4 standard 6-part dispatch template (goal & exact paths, whitelist, blacklist, acceptance commands, output format, accounting rules).
- **`templates/login_profile.example.bat`**: isolated multi-account login example (ASCII + CRLF, overriding only `USERPROFILE`/`HOME`).

### Sanitization Scope

- All docs, script usage notes, and templates remove personal local paths, usernames, local proxy ports, real account balances, and private project or business names.
- Placeholders `<WORKSPACE>`, `<STATE_DIR>`, `<CLI_BIN>`, `<MODEL>`, `~/.gemini/`, `~/.codex/`, and slots `acc1`/`acc2`/`acc3` are used throughout; credits are documented only as quota rules and thresholds, with no real balances.

### Compatibility

- Compatible with v2.0.0 / v1.0.0 dispatch log headers; `dispatch_cb.ps1` converts and writes `credit` into `codebuddy_dispatch_log.csv` without duplicates.
- `SETUP_PROMPT.md`, `README.md`, and `README.en.md` are updated to the v4.0.0 setup flow.

---

# v2.0.0 — 100% 覆盖式省额度升级

## 中文说明

v2.0.0 将 **cli-quota-collaboration** 从「常态化委派」升级为「全流程覆盖」的额度治理方案：从任务决策、模型路由、上下文管理到成本核算，四个环节全部标准化，让主模型额度消耗可预测、可复盘、可优化。

### 新增内容

- **`SKILL.md` v2.0**：引入 2×2 决策矩阵与量化阈值、L0~L4 分级模型路由、上下文与记忆管理（`/compact` 阈值）、`est_credit` 成本核算；新增 worktree 隔离与 2~4 段派单规范。
- **`templates/GLOBAL_MEMORY_THIN.md`**：瘦身版全局规则（≤2.5 KB），只保留路由表与红线，避免挤占上下文。
- **`templates/PROJECT_STATE.template.md`**：项目状态文件模板（≤80 行），用状态文件替代长篇历史回溯。
- **`docs/CASE_STUDY_V2.md`**：高频多项目研发的脱敏复盘，拆解四大常见额度黑洞（长上下文滚雪球、内联大命令绕道、总控窗长文本、跨天老窗包袱）与 v2.0 治理收益。
- **`scripts/audit_transcripts.py`**：仅依赖标准库的 transcript 审计脚本，支持 `--dir` / `--since` / `--hours`，汇总 token、模型/项目/小时分布与 Top 10 会话。

### 变更内容

- **`README.md` / `README.en.md`**：升级到 v2.0，补充四层机制、实测对比与新仓库结构。
- **`SETUP_PROMPT.md`**：接入流程适配 v2.0，新增瘦身全局规则写入、`PROJECT_STATE.md` 初始化与审计脚本可选步骤。

### 兼容性

- 与 v1.0.0 的派单日志格式兼容；新增成本字段写入 `notes` 列，不破坏既有 CSV 表头。
- 所有文档与模板均保持脱敏，使用 `<WORKSPACE>`、`~/.gemini/`、`~/.codex/` 等占位符。

---

## English

v2.0.0 upgrades **cli-quota-collaboration** from "always-on delegation" to full-coverage quota governance: task decision, model routing, context management, and cost accounting are now standardized end to end.

### Added

- **`SKILL.md` v2.0**: 2×2 decision matrix with quantified thresholds, L0–L4 model routing, context/memory management (`/compact` thresholds), and `est_credit` accounting; adds worktree isolation and a 2–4 part dispatch spec.
- **`templates/GLOBAL_MEMORY_THIN.md`**: thin global rules (≤2.5 KB) keeping only routing and redlines.
- **`templates/PROJECT_STATE.template.md`**: ≤80-line project state template to replace long history replay.
- **`docs/CASE_STUDY_V2.md`**: a 22-working-day, four-project retrospective with category-level savings and v1.0 leak analysis, targeting 60%–70% savings in v2.0.
- **`scripts/audit_transcripts.py`**: stdlib-only transcript audit supporting `--dir` / `--since` / `--hours`, summarizing tokens by model/project/hour and Top 10 sessions.

### Changed

- **`README.md` / `README.en.md`**: upgraded to v2.0 with the four mechanisms, benchmark comparison, and new structure.
- **`SETUP_PROMPT.md`**: setup flow updated for v2.0, adding thin global rules, `PROJECT_STATE.md` initialization, and an optional audit step.

### Compatibility

- Compatible with v1.0.0 dispatch logs; cost fields go into the `notes` column without changing the CSV header.
- All docs and templates remain sanitized with `<WORKSPACE>`, `~/.gemini/`, and `~/.codex/` placeholders.

---

# v1.0.0 — Initial Public Release

## 中文说明

首次公开发布 **cli-quota-collaboration**：一套让 **Antigravity / Codex 主模型** 与 **本机免费编码 CLI（如 CodeBuddy CLI）** 常态化协同工作的 Skill 与工程规范。

### 本次包含内容
- **标准 Skill（`SKILL.md`）**：涵盖任务决策表、6 段式派单模板、PowerShell 管道防转义、精确路径注入、写前 Git 检查点、失败 2 次兜底及分级验收。
- **一键接入文档（`SETUP_PROMPT.md`）**：直接丢给 Antigravity 或 Codex 客户端，即可自动完成 CLI 探测、Skill 安装、全局记忆追加与冒烟测试。
- **项目模板（`templates/`）**：提供 `CLI_PROJECT_RULES.md`（可重命名为 `CODEBUDDY.md` / `AGENTS.md`）与 `dispatch_log.csv` 复盘日志模板。
- **中英文双语发布页**：`README.md` 与 `README.en.md`。

---

## English

Initial public release of **cli-quota-collaboration**: an always-on workflow and Skill for pairing a primary coding agent (**Antigravity / Codex**) with a free/low-cost local coding CLI (such as **CodeBuddy CLI**) to cut premium token consumption.

### What's Included
- **Standard Skill (`SKILL.md`)**: Task decision matrix, 6-part dispatch template, Windows PowerShell stdin piping fix, exact reference path injection, pre-edit Git checkpoints, 2-retry fallback, and tiered diff review.
- **One-Click Setup (`SETUP_PROMPT.md`)**: Paste directly into Antigravity or Codex to auto-detect your local CLI, install the Skill, append global rules, and run a smoke test.
- **Templates (`templates/`)**: `CLI_PROJECT_RULES.md` (`CODEBUDDY.md` / `AGENTS.md` template) and `dispatch_log.csv`.
- **Bilingual Documentation**: `README.md` (zh-CN) and `README.en.md` (en).
