# 运行环境

完整安装遵循[仓库安装说明](https://github.com/qmtdlt/LineCue/blob/main/INSTALL.md)，环境就绪后执行[账号与书架配置](configure.md)。以下为维护与手动排查命令。Windows 虚拟环境的解释器位于 `Scripts/python.exe`。

以 macOS、Python 3.12、FFmpeg（包含 ffprobe）为验证环境。在 Skill 目录下执行。默认任务区是 `~/.linecue-producer/<任务ID>/`，可通过 `LINECUE_HOME` 指向仓库和同步盘之外的私人目录。所有后续命令沿用同一个环境。

```sh
VENV="$HOME/.local/share/linecue/venv"
uv venv --allow-existing --python 3.12 "$VENV"
uv pip install --python "$VENV/bin/python" -r scripts/requirements.txt
linecue_produce() { "$VENV/bin/python" scripts/produce.py "$@"; }
linecue_produce --help
```

解析只需要基础依赖。没有 uv 时可用 Python 3.12 的 venv 和 pip。不要将密钥写进命令行、书籍或仓库。

## 语音调用

新书先看 `prepare` 返回的 `languageHint`，包含 EPUB 声明的语言、正文汉字数和拉丁字母词数。对照实际正文判断，尤其注意多语言书籍。让用户选择服务后才执行下列命令，只使用本书所选服务的密钥。两家可同时配置，按环境变量优先、其次本机已关联的文件或系统凭据库读取。

| 服务 | 生成三份同文样音 | 选定音色后制作整书（示例音色） |
| --- | --- | --- |
| OpenAI | `linecue_produce preview ID --provider openai` | `linecue_produce run ID --provider openai --voice marin` |
| Gemini | `linecue_produce preview ID --provider gemini` | `linecue_produce run ID --provider gemini --voice Algenib --batch` |

用户要换一批时，在试听命令后加同一服务的 `--voices 音色1 音色2 音色3`。换服务时重新试听。已开工的任务直接 `linecue_produce run ID`，沿用原服务、模型和音色。

- **Gemini**　使用 `gemini-3.8-flash-tts`，可通过 `GEMINI_API_KEY` 提供密钥。用户有自己的密钥启动器时，按本机约定用它启动 Python，无需把密钥复制到项目。标准 [Interactions 朗读接口](https://aistudio.google.com/docs/speech-generation#single-speaker)使用 `store: false`，这不会改变[免费层数据使用条款](https://aistudio.google.com/docs/terms#unpaid-services)。批量模式另用云端文件传送朗读请求和结果。
- **OpenAI**　指定 `--provider openai`，使用 OpenAI Realtime，可通过 `OPENAI_API_KEY` 提供密钥。两家服务的音色不能混用。
- `linecue_produce preview ID --provider gemini` 用标准接口生成三份同文试听。选声前只生成样音。两家服务均不自动切换，HTTP 429 时暂停，核对配额及频率再恢复。
- Gemini 标准接口的请求频率按项目设置。若每分钟上限为 3 次，可在启动前执行 `export LINECUE_GEMINI_INTERVAL=21`，让同一进程的标准请求至少间隔 21 秒。续作普通任务也要设置。每日次数用尽时，延长请求间隔无效，待[项目配额](https://aistudio.google.com/docs/rate-limits)恢复后再续作。
- 试听与正文都可能消耗额度。返回的 token 用量不等同于实际扣费。切换供应商试听时用量按服务分别统计。不要把两种服务的 token 相加计价。

## Gemini 批量生产

先安装下方的本地对齐依赖。生产时将 `ID` 和示例音色替换为实际值。为兼容原来的普通任务，命令行首次启用批量模式需显式传入 `--batch`。

| 用途 | 命令 |
| --- | --- |
| 新书选声后直接制作 | `linecue_produce run ID --provider gemini --voice Algenib --batch` |
| 将已暂停的普通 Gemini 任务迁移到批量模式 | `linecue_produce run ID --batch` |
| 已记录音色的任务先试制两个新片段，等到完成本地对齐 | `linecue_produce run ID --batch --pilot` |
| 小批验证通过后继续整书，或恢复已进入批量模式的任务 | `linecue_produce run ID` |
| 已进入批量模式的任务只推进一轮 | `linecue_produce run ID --once` |
| 仅读取本地进度 | `linecue_produce status ID` |

迁移时保留已尝试片段的编号、校验过的音频及重试次数。未尝试的片段在同一小节内按顺序合并，单片段最多 600 个朗读稿字符，段间另加换行。按章分批，每批最多 24 个片段。

首次选声后需要小批验证时，在新书命令末尾加 `--pilot`。试制取首个待处理章节的前两个新片段，使用真实正文，消耗额度，成功后复用。试制过程中断或只推进一轮后，若仍要限制在这两段，续作时继续加 `--pilot`。如果试制成功且还有正文，程序会正常停在 `paused`。检查朗读音色、段间停顿、逐句跳转后，去掉 `--pilot` 继续整书，无需重新选声。

批量模式用 [Files API](https://aistudio.google.com/docs/files) 上传 JSONL，每行一条带片段标识的 `generateContent` 请求，交给 [Batch API](https://aistudio.google.com/docs/batch-api) 异步处理。只发送朗读文本和合成所需参数，原书与原文映射保留在本地。批量结果含音频，勿把请求文件、结果、批次记录或密钥提交到 Git。批量使用[独立配额](https://aistudio.google.com/docs/rate-limits#batch-api)和[批量价格](https://aistudio.google.com/docs/pricing#gemini-3.8-flash-tts)，需使用支持该模型批量调用的付费项目。

`waiting` 表示等待云端结果，`run` 默认每 60 秒查询一次。`--once` 可能提交批次、下载结果或执行对齐，返回后需再次运行才能继续推进。若因故障进入 `paused`，排查原因后用原任务续作，保留批次标识和片段记录。丢失创建响应时先按已存标识找回批次，避免重复提交和计费。单片段首次失败后最多自动再试 3 次，跨进程累计。只有用户明确要求重试已达上限的片段时才加 `--retry-failed`。

批量结果文件有保存期限。遇到单批文件暂时无法下载时，工具先收取其他可用结果，再报告错误。结果在本地解码失败时先排查格式，恢复后重读同一份结果。返回的音频可能超出朗读稿，尤其是列表和日程等有规律的段落。核对正文边界后再发布。

## 对齐与续作

首次完整生产前安装本地对齐依赖，确保 ffmpeg 和 ffprobe 在 PATH。首次运行会从 Hugging Face 下载固定版本的 Qwen3-ForcedAligner 权重（约 1.8 GB），使用 CPU 推理，之后复用本机模型缓存。预留片段 WAV 所需空间，约每小时 173 MB，加上模型、环境、源文件和成品。

```sh
uv pip install --python "$VENV/bin/python" -r scripts/alignment-requirements.txt
command -v ffmpeg && command -v ffprobe
```

任务 ID 来自源文件内容。仅当原任务仍在同一任务区时，再次 `prepare` 才会返回原任务。第二轮云端核验清理后，`prepare` 会新建任务。查进度只用 `status`。

首次 `run` 会固定计划和音色。状态文件记录任务阶段及进度，`parts` 下的逐片段 JSON 记录尝试次数、已返回的用量和时间轴。对齐失败可复用合成好的 WAV。进程异常退出后即使显示 `running`，也可以用 `run` 恢复，文件锁会阻止并发执行。缺少凭据、模型或插件时保留任务并说明缺项，不能用占位音频交付。
