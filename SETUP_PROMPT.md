# 一键接入文档 v4.0.0（直接丢给 Antigravity 或 Codex 客户端使用）

> **使用方式**：把本文件全文复制发送给你的 **Antigravity** 或 **Codex** 客户端（或作为附件/路径引用）。客户端会探测本机 CLI、安装 v4.0.0 `SKILL.md`、复制 `scripts/*.ps1` 与 `templates/*`、初始化 `account_credits.json`，并执行 0 积分冒烟测试。

---

## 请 AI 客户端按以下步骤配置「四路效率优先集群」省额度工作流：

### 第 1 步：探测本机可用的编码 CLI 与登录状态

检查当前操作系统，按优先级探测本地编码 CLI：

1. **CodeBuddy CLI**（Windows 常见路径：`%LOCALAPPDATA%\codebuddy\bin\codebuddy.exe` 或 `codebuddy`；macOS/Linux：`which codebuddy`）
2. **Gemini CLI**（旁路只读专家，可选；若未安装则跳过 L3 旁路并在报告中标注）
3. **其他用户指定的本地 CLI**（如 `qwen`、`opencode` 等）

探测时请确认：

- 可执行文件的绝对路径；
- 非交互静默参数（如 `--model <MODEL> --no-session-persistence --output-format json`）；
- 运行一次 1 句话只读冒烟测试（如返回 `{"ok": true}`），确认无需人工交互；
- 若支持多账号，仅使用脱敏槽位 `acc1`/`acc2`/`acc3`，不要写入个人用户名、个人目录、本机代理端口或真实账号标识；
- **若未检测到或未登录**：暂停并提示我先安装/登录，再继续。

### 第 2 步：落盘 `SKILL.md` v4.0.0

将本仓库 `SKILL.md` 写入对应技能目录，并把 `<CLI_BIN>`、`<MODEL>` 替换为第 1 步实测值：

- **Antigravity**：`~/.gemini/config/skills/cli-quota-collaboration/SKILL.md`
- **Codex**：`~/.codex/skills/cli-quota-collaboration/SKILL.md`（或工作区 `.agents/skills/...`）

> v4.0.0 Skill 已内置四路集群分工、`≤50` 行直出规则、`60s/90s/401` 防假死早停、Mutex 三号均衡、同 IP 并发风控与 `80k/120k/150k` 上下文阶梯。

### 第 3 步：复制执行脚本到工作区

将本仓库脚本复制到 `<WORKSPACE>/scripts/`（若目标目录已有同名脚本，先备份再覆盖）：

- `scripts/dispatch_cb.ps1`：CodeBuddy 统一入口（默认 `-TimeoutSec 180`、`-HeartbeatSec 60`、`-StallTimeoutSec 90`、`-RetryOnStall`、`-Account auto`）；
- `scripts/dispatch_gemini.ps1`：Gemini CLI 旁路只读入口（`plan=60s`、`auto_edit=120s`）；
- `scripts/audit_dispatch.py`：派单台账 0-Token 自动对账脚本；
- `scripts/audit_transcripts.py`：transcript 成本审计脚本。

复制后请检查脚本不包含硬编码个人路径、个人用户名、本机代理端口或真实余额；代理与 Node 路径等本机配置通过环境变量或命令行参数注入。

### 第 4 步：复制模板并写入全局规则（不覆盖已有内容，仅追加）

1. 将 `templates/*` 复制到 `<WORKSPACE>/templates/`。
2. 读取 `templates/GLOBAL_MEMORY_THIN.md` 全文，追加到全局规则文件末尾：
   - **Antigravity**：`~/.gemini/GEMINI.md`
   - **Codex**：`~/.codex/AGENTS.md`
3. 要求：
   - 只追加，不覆盖已有章节；
   - 若原文件已超过 **3~4 KB**，提示我精简旧内容，保持全局记忆瘦身；
   - 追加后确认总大小仍 **≤2.5 KB**（该模板本身即按此预算设计）。

### 第 5 步：初始化项目状态与积分账本

1. **项目状态**：读取 `templates/PROJECT_STATE.template.md`，复制为当前仓库根目录的 `PROJECT_STATE.md`；用第 1 步结果填写「环境与入口」（主模型、执行 CLI / 模型、`<WORKSPACE>`、验收命令），确认 **≤80 行**。
2. **项目规则**：按需将 `templates/CLI_PROJECT_RULES.md` 复制为仓库根目录的 `CODEBUDDY.md` 或 `AGENTS.md`。
3. **派单日志**：将 `templates/dispatch_log.csv` 复制为 `<WORKSPACE>/codebuddy_dispatch_log.csv`（表头 `date,project,task_type,mode,first_pass_success,retries,notes`）。
4. **积分账本**：以 `templates/account_credits.example.json` 初始化 `<WORKSPACE>/account_credits.json`：
   - 仅保留脱敏账号槽位 `acc1`/`acc2`/`acc3`；
   - `deepseek-v4.1-flash` 单号 `100` 积分/日、三号总池 `300` 积分/日；
   - 均衡策略为 `equalize` → `daily_even` 两阶段动态均衡，单号 `<=5` 积分硬拦截；
   - 账本只记录额度规则与消耗记账字段，不填入任何真实余额或凭证。

### 第 6 步：执行 0 积分冒烟测试

使用免费模型执行一次只读冒烟，确认 **0 积分消耗**、心跳正常、返回 JSON 且无交互阻塞：

```powershell
cd <WORKSPACE>
.\scripts\dispatch_cb.ps1 -PromptFile smoke_prompt.md -WorkDir <WORKSPACE> -Project setup-smoke -TaskType smoke -Mode plan -Model hy4flash-free -Account auto -TimeoutSec 180 -HeartbeatSec 60
```

- `smoke_prompt.md` 内容：`只读任务：请输出 {"ok": true, "model": "<MODEL>"}，不要读取或修改任何文件。`
- 预期：返回 JSON 含 `"ok": true`；台账记录 `est_credit=0`；若出现 `401`，按脚本提示对相应账号重新 `/login` 后重试一次。
- 若需验证 Gemini 旁路（不占关键路径，可选）：`.\scripts\dispatch_gemini.ps1 -PromptFile smoke_prompt.md -WorkDir <WORKSPACE> -Mode plan -Project setup-smoke -TaskType smoke`。

### 第 7 步：建立审计基线并汇报

1. 可选运行 `python scripts/audit_dispatch.py --days 5` 核查台账与各池健康度；
2. 若本机存在会话 transcript 目录，运行 `python scripts/audit_transcripts.py --dir <TRANSCRIPT_DIR> --hours 24` 记录 token / 模型分布基线；
3. 向我汇报：CLI 路径与模型、Skill 与全局规则写入路径、脚本与模板复制路径、`account_credits.json` 初始化结果、0 积分冒烟测试结果。

---

## 冒烟测试建议提示词

```
只读任务：请输出 {"ok": true, "model": "<MODEL>"}，不要读取或修改任何文件。
```
