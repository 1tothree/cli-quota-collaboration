# 一键接入文档 v2.0（直接丢给 Antigravity 或 Codex 客户端使用）

> **使用方式**：把本文件全文复制发送给你的 **Antigravity** 或 **Codex** 客户端（或作为附件/路径引用）。客户端会探测本机 CLI、安装 v2.0 Skill、写入瘦身版全局规则、初始化项目状态文件，并完成冒烟测试。

---

## 请 AI 客户端按以下步骤配置「100% 覆盖式省额度工作流」：

### 第 1 步：探测本机可用的免费/低成本编码 CLI

检查当前操作系统，按优先级探测本地编码 CLI：

1. **CodeBuddy CLI**（Windows 常见路径：`%LOCALAPPDATA%\codebuddy\bin\codebuddy.exe` 或 `codebuddy`；macOS/Linux：`which codebuddy`）
2. **其他用户指定的本地 CLI**（如 `gemini`、`qwen`、`opencode` 等）

探测时请确认：

- 可执行文件的绝对路径；
- 非交互静默参数（如 `--model <MODEL> --no-session-persistence --output-format json`）；
- 运行一次 1 句话只读冒烟测试（如返回 `{"ok": true}`），确认无需人工交互。
- **若未检测到或未登录**：暂停并提示我先安装/登录，再继续。

### 第 2 步：落盘 `SKILL.md` v2.0

将本仓库 `SKILL.md` 写入对应技能目录，并把 `<CLI_BIN>`、`<MODEL>` 替换为第 1 步实测值：

- **Antigravity**：`~/.gemini/config/skills/cli-quota-collaboration/SKILL.md`
- **Codex**：`~/.codex/skills/cli-quota-collaboration/SKILL.md`（或工作区 `.agents/skills/...`）

> v2.0 Skill 已内置 2×2 决策矩阵、L0~L4 分级路由、上下文 `/compact` 阈值与成本核算规范，无需再手工粘贴长规则。

### 第 3 步：写入瘦身版全局规则（不覆盖已有内容，仅追加）

读取本仓库 `templates/GLOBAL_MEMORY_THIN.md` 全文，追加到全局规则文件末尾：

- **Antigravity**：`~/.gemini/GEMINI.md`
- **Codex**：`~/.codex/AGENTS.md`

要求：

- 只追加，不覆盖已有章节；
- 若原文件已超过 **3~4 KB**，提示我精简旧内容，保持全局记忆瘦身；
- 追加后确认总大小仍 **≤2.5 KB**（该模板本身即按此预算设计）。

### 第 4 步：初始化项目状态文件

1. 读取 `templates/PROJECT_STATE.template.md`，复制为当前仓库根目录的 `PROJECT_STATE.md`。
2. 用第 1 步结果填写「环境与入口」：主模型、执行 CLI / 模型、`<WORKSPACE>`、验收命令。
3. 确认文件 **≤80 行**；后续每完成一个任务更新一次。

### 第 5 步：初始化派单日志并汇报

1. 在工作区或 scratch 目录创建 `dispatch_log.csv`，表头为：
   `date,project,task_type,mode,first_pass_success,retries,notes`
2. 写入第 1 条冒烟测试基线记录，`notes` 中标注 `est_credit=0`（冒烟不计费）。
3. 向我汇报：CLI 路径与模型、Skill 与全局规则写入路径、`PROJECT_STATE.md` 路径、冒烟测试结果。

### 第 6 步（可选）：建立成本审计基线

若本机存在会话 transcript 目录，运行：

```bash
python scripts/audit_transcripts.py --dir <TRANSCRIPT_DIR> --hours 24
```

记录当前 token / 模型分布作为基线，后续每周对比一次节省率变化。

---

## 冒烟测试建议提示词

```
只读任务：请输出 {"ok": true, "model": "<MODEL>"}，不要读取或修改任何文件。
```
