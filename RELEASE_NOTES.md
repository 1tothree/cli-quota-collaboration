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
