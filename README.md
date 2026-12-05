<div align="center">

# cli-quota-collaboration

**主模型（Antigravity / Codex）+ 本机免费编码 CLI 常态化协同省额度方案 · v2.0**

[简体中文](./README.md) · [English](./README.en.md) · [一键接入](./SETUP_PROMPT.md) · [Release Notes](./RELEASE_NOTES.md) · [实战复盘](./docs/CASE_STUDY_V2.md)

<img src="./assets/hero.jpg" alt="主模型与本地 CLI 协同" width="460" />

*“老板再多派点轻量活，主模型只管架构拆解和验收，重体力活交给我！”*

</div>

---

## v2.0 做了什么？

v1.0 解决了「把重活派给免费 CLI」。v2.0 进一步回答三个问题：**什么活该派、派给哪一档模型、派完之后到底省了多少。**

- **2×2 决策矩阵**：按「上下文依赖度 × 输出体量」四象限 + 量化阈值，30 秒判定自办还是委派。
- **L0~L4 分级路由**：零 Token 直答 → 免费模型 → 低成本模型 → 强模型 CLI → 主模型亲办，按成本逐级匹配，禁止跳级。
- **上下文与记忆管理**：全局记忆瘦身（≤2.5 KB）+ 状态文件（≤80 行）+ 主动 `/compact` 阈值，堵住「上下文膨胀」这个隐形漏损。
- **成本核算与审计**：`est_credit` 记账 + `audit_transcripts.py` 自动汇总 token、模型分布与 Top 会话，节省率可量化。

---

## 为什么做这个项目？

在日常 AI 辅助研发中，**长日志分析、单测补齐、批量样式/文案修改、独立脚本编写、文档与日报生成**往往最消耗主模型（Gemini / Claude / GPT）的高级套餐额度，但这些工作并不需要最强推理模型亲自逐行输出。

`cli-quota-collaboration` 提供一套**开箱即用、全脱敏、经过真实高频开发验证**的双模型协同工作流：

- **主模型（Antigravity / Codex）**：聚焦需求澄清、架构设计、跨模块耦合重构、浏览器/MCP/视觉协同与**分级验收**。
- **本机免费/低成本 CLI（如 CodeBuddy CLI）**：常态化承接边界清晰、独立性强、机械重复或高输出消耗的执行任务。

---

## 核心特性

- **常态化优先委派（无论剩余额度多少）**：每次任务先拆解轻量/独立子任务外包给本地 CLI，不等到额度见底才补救。
- **2×2 决策矩阵 + 量化阈值**：文件数、参考行数、输出行数、命令回传行数都给出明确阈值，减少拍脑袋。
- **L0~L4 分级模型路由**：小任务不滥用强模型，复杂任务不硬塞免费模型，失败自动升级到主模型兜底。
- **上下文预算管理**：
  - 全局规则只保留路由与红线，瘦身至 **≤2.5 KB**，细节按需读取 Skill。
  - 每个仓库维护 **≤80 行** 的 `PROJECT_STATE.md`，新会话先读它而非回溯长历史。
  - **5~8 轮**轻量整理、**12~15 轮**或 **>60%** 上下文占用即 `/compact`。
- **实战避坑固化**：
  - **Windows PowerShell 防转义**：长提示词先写临时文件再管道传入（`Get-Content -Raw prompt.md | codebuddy -p ...`）。
  - **精确参考路径注入**：派单附精确路径，显著压低 CLI 盲找试错轮数。
  - **写前检查点与安全红线**：`acceptEdits` 前先核对 Git 状态或备份；严禁删目录、`git push`、`reset --hard` 及触碰密钥/运行时缓存。
  - **失败 2 次兜底 + 分级验收**：同一任务最多重试 2 次，验收先看 `git diff --stat` 与测试结论，仅细查核心 diff。

---

## 实测效果

v2.0 的设计来自高频多项目日常研发的脱敏复盘（详见 [docs/CASE_STUDY_V2.md](./docs/CASE_STUDY_V2.md)）：

| 阶段 | 观测结果（脱敏量级） |
| :--- | :--- |
| v1.0 基线 | 高频工作日主模型周额度仍消耗 **30%~40%** |
| 主要漏损 | 长会话上下文膨胀（峰值可达 300K~400K+）、终端内联大命令绕道、跨天老窗包袱 |
| v2.0 目标 | 同等业务量下主模型消耗再降 **60%~70%**，首次派单成功率 ≥90% |
| 收益最大项 | 治理长上下文滚雪球 + 堵住内联脚本漏洞 + 同类多篇 0-Token 模板并发批产 |

> 数据口径与拆解方法见案例文档；所有项目名、路径与主机均已脱敏。

---

## 30 秒快速开始

### 方式一：直接丢给 Antigravity / Codex 自动配置（推荐）

1. 确认本机已安装并登录至少一个本地编码 CLI（例如 [CodeBuddy CLI](https://www.codebuddy.ai/)）。
2. 将本仓库的 **[SETUP_PROMPT.md](./SETUP_PROMPT.md)** 全文发送给你的 **Antigravity** 或 **Codex** 客户端。
3. 客户端会自动探测 CLI、安装 `SKILL.md`、写入瘦身版全局规则、初始化 `PROJECT_STATE.md` 并完成冒烟测试。

### 方式二：手动安装

- **Skill**：将 `SKILL.md` 复制到 `~/.gemini/config/skills/cli-quota-collaboration/SKILL.md`（Codex 对应 `~/.codex/skills/`）。
- **全局规则**：把 `templates/GLOBAL_MEMORY_THIN.md` 追加到 `~/.gemini/GEMINI.md` 或 `~/.codex/AGENTS.md`。
- **项目状态**：把 `templates/PROJECT_STATE.template.md` 复制为仓库根目录的 `PROJECT_STATE.md`。

---

## 仓库结构

```text
cli-quota-collaboration/
├── assets/
│   └── hero.jpg                     # 主图
├── docs/
│   └── CASE_STUDY_V2.md             # v2.0 实战复盘与数据拆解
├── scripts/
│   └── audit_transcripts.py         # transcript token / 工具调用审计脚本
├── templates/
│   ├── GLOBAL_MEMORY_THIN.md        # 瘦身版全局规则（≤2.5 KB）
│   ├── PROJECT_STATE.template.md    # 项目状态文件模板（≤80 行）
│   ├── CLI_PROJECT_RULES.md         # 项目级规则模板（可重命名为 CODEBUDDY.md / AGENTS.md）
│   └── dispatch_log.csv             # 派单效果复盘日志模板
├── README.md                        # 中文发布页
├── README.en.md                     # English Release Page
├── RELEASE_NOTES.md                 # 版本发布说明
├── SETUP_PROMPT.md                  # 一键接入提示词
├── SKILL.md                         # 标准 Skill 规范（v2.0，全脱敏）
├── LICENSE                          # MIT
└── .gitignore
```

---

## License

[MIT](./LICENSE)
