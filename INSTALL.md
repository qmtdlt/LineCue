# 给 Agent 的随句安装流程

用户把本仓库地址交给你安装随句时，由你执行以下步骤。先把不涉及账号的工作做完，再引导用户配置。单纯询问项目、代码评审或浏览链接时不改动电脑。需要能在用户本机执行命令，远程沙箱中的安装不会出现在用户的电脑上。

## 1. 先完成本机安装

1. 复用用户指定的仓库，或执行 `git clone --depth 1 https://github.com/qmtdlt/LineCue.git` 到新的本地目录。没有 Git 时可下载该仓库的 [main 源码包](https://github.com/qmtdlt/LineCue/archive/refs/heads/main.zip) 并解压。进入仓库根目录，核对来源和安装脚本。不要把电子书或密钥放在这里。
2. 告知用户将安装到当前账号，首次会从 Hugging Face 下载约 1.8 GB 的逐句对齐模型。检查磁盘空间、网络和系统架构，另外留出 Python、依赖和以后制作的空间。系统需要用户授权时说明用途。按当前 Agent 确定安装目标，不问用户选哪家朗读。
3. 检查 `uv --version`、`ffmpeg -version` 和 `ffprobe -version`。缺什么就装什么。优先用现有包管理器，macOS 可用 `brew install uv ffmpeg`，Windows 可用 `winget install --id astral-sh.uv -e` 和 `winget install --id Gyan.FFmpeg -e`，Ubuntu 可用 `apt install ffmpeg` 和 [uv 官方安装方式](https://docs.astral.sh/uv/getting-started/installation/)。没有包管理器时按 [FFmpeg 官方下载页](https://ffmpeg.org/download.html) 为本机安装包含这两个程序的版本。刷新当前会话的 PATH 并复查。不要要求用户自己搭建 Python 环境。
4. 只运行当前 Agent 对应的一条命令。脚本会准备 Python 3.12、独立环境、依赖、模型和用户级 Skill。安装前后都不需要书或 Key。

| 当前 Agent | 在仓库根目录执行 | 用户级 Skill 目录 |
| --- | --- | --- |
| [Codex](https://developers.openai.com/codex/skills/) | `uv run --no-project --python 3.12 python install.py --agent codex` | `~/.agents/skills/linecue-producer` |
| [Claude Code](https://code.claude.com/docs/en/skills) | `uv run --no-project --python 3.12 python install.py --agent claude` | `~/.claude/skills/linecue-producer` |
| [Gemini CLI](https://geminicli.com/docs/cli/tutorials/skills-getting-started/) | `uv run --no-project --python 3.12 python install.py --agent gemini` | `~/.gemini/skills/linecue-producer` |

## 2. 接着完成引导

安装成功的最后一行 JSON 包含 `runtime: ok`、`skill` 和 `python`。这仅表示依赖、样书解析、FFmpeg 和真实模型加载通过。进入返回的 Skill 目录，**立即阅读并执行 [账号与书架配置](.agents/skills/linecue-producer/references/configure.md)**。不要在此处结束，也不要把安装命令发给用户自行执行。当前会话未重新发现 Skill 时直接读安装目录里的 `SKILL.md`。需要时刷新技能列表或在下一会话确认发现。

## 中断和恢复

- 网络、磁盘或模型下载异常时排查对应步骤，再执行原命令。优先复用已有 Hugging Face 缓存，勿清空任务目录。已有相同 Skill 可以重跑。有不同版本或改动时先对比，得到用户同意后将原目录备份到技能搜索范围之外再安装。保留原任务、密钥和用户配置。
- 账号引导中断时直接从已安装的 `references/configure.md` 继续。重复安装时不覆盖配置，不触发试听、合成或同步。
- 环境实测以 Apple Silicon Mac 为主。Windows 和 Linux 需按本机结果报告。Google Drive 桌面同步及云端核验还依赖本机客户端和当前 Agent 的连接能力，缺少时可完成本地制作配置。
