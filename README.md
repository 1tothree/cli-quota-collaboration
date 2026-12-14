<div align="center">

# cli-quota-collaboration

**主模型（Antigravity / Codex）+ 本机编码 CLI 四路效率优先集群常态化协同省额度方案 · v4.0.0**

[简体中文](./README.md) · [English](./README.en.md) · [一键接入](./SETUP_PROMPT.md) · [Release Notes](./RELEASE_NOTES.md) · [实战复盘](./docs/CASE_STUDY_V2.md)

<img src="./assets/hero.jpg" alt="主模型与本地 CLI 协同" width="460" />

*“老板再多派点轻量活，主模型只管架构拆解和验收，重体力活交给四路集群！”*

</div>

---

## v4.0.0 做了什么？

v2.0 解决了「全流程覆盖的额度治理」。v4.0.0 把执行侧升级为 **四路效率优先集群（3× CodeBuddy + 1× Gemini 旁路只读）**，补齐防假死、防并发风控与多账号均衡，让委派在生产环境里更稳、更快、更可观测。

### 四路效率优先集群

| 路 | 角色 | 配置与适用任务 |
| :--- | :--- | :--- |
| **CodeBuddy × 3（`acc1`/`acc2`/`acc3`）** | 编码 / 中文 / HTML / 中短脚本主力 | `deepseek-v4.1-flash` 主力池，单号 `100` 积分/日、三号总池 `300`/日；`equalize` 削峰 → `daily_even` 日均分两阶段动态均衡，单号低至 `<=5` 积分即硬拦截。`hy4flash-free`（0 积分）在 `-Account auto` 下自动跨三号轮询打散并发。 |
| **Gemini CLI（`account` 模式）** | 旁路只读专家（非关键阻塞路径） | 独立日配额；`-Mode plan` 做只读审查 / 架构评估 / 开源分析（默认 `60s`），`-Mode auto_edit` 仅旁路异步写改补充（默认 `120s`）。失败 / 超时自动提取 `stderr` 末尾摘要写入台账 `notes`。 |

> 日额水位动态漂移：单号 `<60/100` 各打主场；`60~84/100` DeepSeek 收缩至核心中文长文与复杂 HTML，其余由均衡池承接；`>=85/100` 或单号 `<=5` 拦截、停派 DeepSeek 大单，由「混元 4 主力写改 + Gemini 旁路只读审查」双免池接管，**严禁回流主模型**。

### 从 v2 到 v4 的核心升级

- **单文件锚点 `≤50` 行直出**：高逻辑 + 短输出、且为单文件锚点精确改动的任务（`≤50` 行），由主模型直接输出并保持极简回复，不再机械派单；超过阈值仍按 2×2 矩阵委派。
- **60s 心跳 / 90s 假死早杀 / `401` 早停**：`dispatch_cb.ps1` 内置 C# 异步进程采集与 `-HeartbeatSec 60` 本地心跳（每 60 秒输出 `[HEARTBEAT]`，`active`/`stalled` 判定，0 Token）；`-StallTimeoutSec 90` 命中假死即早杀，并配合 `-RetryOnStall`（默认开启）自动换号重派 1 次，免费池失败直接升级 `deepseek-v4.1-flash`；命中 `401 Authentication required` 时直接早停（`exit 401`），提示对应账号重新 `/login`。另有 `-TimeoutSec 180` 硬超时熔断（大单可显式 `240`）与 `finally` 保底记账。
- **Mutex 三号均衡**：`account_credits.json` 统一维护三号积分账本，通过 `equalize` → `daily_even` 两阶段均衡与互斥锁避免并发超扣、重复记账和余额漂移；单号 `<=5` 积分硬拦截，免费模型硬归零。
- **同 IP 并发风控与 401 续登**：日常并发保持在 **2~3 路**以内，严禁死循环高频重试；重要项目或大额度场景优先 `acc1` 常规调度，遇 `429` 或异常风控立即退回 `acc1` 单号。Token 约 **3 天**周期性过期（报 `401` 属正常过期非封号），按脚本提示对应账号执行 `codebuddy.exe` 或登录脚本重新 `/login`。
- **`80k / 120k / 150k` 上下文阶梯**：上下文占用达到 **80k** 时轻量整理并更新 `PROJECT_STATE.md`；达到 **120k** 时执行 `/compact` 压缩并落盘关键决策；达到 **150k** 时导出 `≤80` 行状态档并换新窗口，避免长上下文滚雪球。

---

## 为什么做这个项目？

在日常 AI 辅助研发中，**长日志分析、单测补齐、批量样式/文案修改、独立脚本编写、文档与日报生成**往往最消耗主模型（Gemini / Claude / GPT）的高级套餐额度，但这些工作并不需要最强推理模型亲自逐行输出。

`cli-quota-collaboration` 提供一套**开箱即用、全脱敏、经过真实高频开发验证**的主模型协同工作流：

- **主模型（Antigravity / Codex）**：聚焦需求澄清、架构设计、跨模块耦合重构、浏览器/MCP/视觉协同与**分级验收**，只对 `≤50` 行的精确锚点改动直出。
- **执行集群（3× CodeBuddy + 1× Gemini 旁路）**：CodeBuddy 三号均衡池常态化承接编码、中文、HTML、中短脚本与批量机械任务；Gemini 旁路以只读审查、架构评估、开源分析为主，不占关键阻塞路径。

---

## 核心特性

- **常态化优先委派（无论剩余额度多少）**：每轮强制执行 2×2 判定与 L0~L4 执行池派单，不等到额度见底才补救。
- **2×2 决策矩阵 + `≤50` 行直出豁免**：文件数、参考行数、输出行数、命令回传行数都有明确阈值；高逻辑单文件锚点 `≤50` 行由主模型直出。
- **L0~L4 分级模型路由**：
  - **L0**：内置工具 / 本地 Python·PS1·正则（0 Token）。
  - **L1**：`hy4flash-free`（0 积分），`-Account auto` 跨三号轮询。
  - **L2**：`deepseek-v4.1-flash`（三号均衡池，主力编码与长文）。
  - **L3**：`gemini-3-flash-preview`（旁路只读专家，非阻塞）。
  - **L4**：主模型亲办（架构决策、浏览器/MCP/视觉、最终验收与失败兜底）。
- **防假死可观测**：`60s` 本地心跳巡检 `cpu` 与 `trace_*.jsonl`（`stdout` 缓冲期间仍可判活）、`90s` 假死早杀、`-RetryOnStall` 自动换号、`401` 早停提示续登、`failed` / 超时自动摘要入账。
- **多账号均衡与风控**：`account_credits.json` 账本 + Mutex 互斥锁 + `equalize`/`daily_even` 动态均衡 + 同 IP 并发 `2~3` 路约束 + `429` 回退单号。
- **上下文阶梯治理**：`80k` 整理 → `120k` `/compact` → `150k` 换窗；全局规则瘦身至 **≤2.5 KB**，每仓库维护 **≤80 行** 的 `PROJECT_STATE.md`。
- **实战避坑固化**：
  - **Windows PowerShell 防转义**：长提示词先写临时文件再经 `-PromptFile` 或管道传入。
  - **精确参考路径注入**：派单附精确路径与行号，压低 CLI 盲找试错轮数。
  - **写前检查点与安全红线**：`acceptEdits` 前核对 Git 状态或备份；严禁删目录、`git push`、`reset --hard` 及触碰密钥/运行时缓存。
  - **失败 2 次兜底 + 分级验收**：同一任务最多重试 2 次，先看 `git diff --stat` 与测试结论，仅细查核心 diff。

---

## 实测效果

v2.0 的设计来自高频多项目日常研发的脱敏复盘（详见 [docs/CASE_STUDY_V2.md](./docs/CASE_STUDY_V2.md)），v4.0.0 在其上叠加四路集群与防假死治理：

| 阶段 | 观测结果（脱敏量级） |
| :--- | :--- |
| v1.0 基线 | 高频工作日主模型周额度仍消耗 **30%~40%** |
| 主要漏损 | 长会话上下文膨胀（峰值可达 300K~400K+）、终端内联大命令绕道、跨天老窗包袱 |
| v2.0 目标 | 同等业务量下主模型消耗再降 **60%~70%**，首次派单成功率 ≥90% |
| v4.0.0 增益 | 四路集群并行推进 + `≤50` 行直出 + 90s 假死早杀 + Mutex 三号均衡，长尾卡单与空转显著减少 |

> 数据口径与拆解方法见案例文档；所有项目名、路径、主机与账号信息均已脱敏。

---

## 30 秒快速开始

### 方式一：直接丢给 Antigravity / Codex 自动配置（推荐）

1. 确认本机已安装并登录至少一个本地编码 CLI（例如 [CodeBuddy CLI](https://www.codebuddy.ai/)；可选安装 Gemini CLI 作为旁路只读专家）。
2. 将本仓库的 **[SETUP_PROMPT.md](./SETUP_PROMPT.md)** 全文发送给你的 **Antigravity** 或 **Codex** 客户端。
3. 客户端会自动探测 CLI、安装 v4.0.0 `SKILL.md`、复制 `scripts/*.ps1` 与 `templates/*`、初始化 `account_credits.json`，并执行 0 积分冒烟测试。

### 方式二：手动安装

- **Skill**：将 `SKILL.md` 复制到 `~/.gemini/config/skills/cli-quota-collaboration/SKILL.md`（Codex 对应 `~/.codex/skills/`）。
- **脚本**：将 `scripts/dispatch_cb.ps1`、`scripts/dispatch_gemini.ps1`、`scripts/audit_dispatch.py` 复制到 `<WORKSPACE>/scripts/`。
- **全局规则与模板**：按 `templates/` 内说明复制模板；把 `templates/GLOBAL_MEMORY_THIN.md` 追加到 `~/.gemini/GEMINI.md` 或 `~/.codex/AGENTS.md`；把 `templates/PROJECT_STATE.template.md` 复制为仓库根目录的 `PROJECT_STATE.md`。
- **积分账本**：以 `templates/account_credits.example.json` 初始化 `<WORKSPACE>/account_credits.json`（三号各 `100`/日、总池 `300`/日、单号 `<=5` 拦截），仅保存脱敏账号槽位 `acc1`/`acc2`/`acc3`；多账号登录脚本参考 `templates/login_profile.example.bat`。
- **冒烟**：使用 `-Model hy4flash-free` 执行一次只读冒烟（0 积分），确认返回 JSON 且不产生费用。

---

## 仓库结构

```text
cli-quota-collaboration/
├── assets/
│   └── hero.jpg                         # 主图
├── docs/
│   └── CASE_STUDY_V2.md                 # v2.0 实战复盘与数据拆解
├── scripts/
│   ├── dispatch_cb.ps1                  # CodeBuddy 统一入口：心跳/假死早杀/401 早停/多号均衡
│   ├── dispatch_gemini.ps1              # Gemini 旁路只读入口：plan 60s / auto_edit 120s / stderr 摘要
│   ├── audit_dispatch.py                # 派单台账 0-Token 对账与各池健康度审计
│   └── audit_transcripts.py             # transcript token / 工具调用审计脚本
├── templates/
│   ├── GLOBAL_MEMORY_THIN.md            # 瘦身版全局规则（≤2.5 KB）
│   ├── PROJECT_STATE.template.md        # 项目状态文件模板（≤80 行）
│   ├── CLI_PROJECT_RULES.md             # 项目级规则模板（可重命名为 CODEBUDDY.md / AGENTS.md）
│   ├── dispatch_log.csv                 # 派单效果复盘日志模板
│   ├── account_credits.example.json     # 三号积分账本初始化示例（equalize / daily_even）
│   ├── login_profile.example.bat        # 多账号登录隔离示例（纯 ASCII + CRLF）
│   └── PROMPT_TEMPLATE.md               # v4 标准 6 段派单模板（含白名单/黑名单/验收）
├── README.md                            # 中文发布页
├── README.en.md                         # English Release Page
├── RELEASE_NOTES.md                     # 版本发布说明
├── SETUP_PROMPT.md                      # 一键接入提示词
├── SKILL.md                             # 标准 Skill 规范（v4.0.0，全脱敏）
├── LICENSE                              # MIT
└── .gitignore
```

---

## License

[MIT](./LICENSE)
