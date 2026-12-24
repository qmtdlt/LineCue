# 账号与书架配置

在安装脚本返回的 Skill 目录工作。用返回的 Python 执行 `scripts/linecue_config.py`，下文简称 `linecue_config`。例如在 macOS 或 Linux 上：

```sh
VENV="$HOME/.local/share/linecue/venv"
linecue_config() { "$VENV/bin/python" scripts/linecue_config.py "$@"; }
linecue_config status
```

Windows PowerShell 可用 `function Invoke-LineCueConfig { & "$HOME/.local/share/linecue/venv/Scripts/python.exe" scripts/linecue_config.py @args }`，用 `Invoke-LineCueConfig` 替换下文的 `linecue_config`。每个新终端需重新定义，或直接用完整命令。

## 1. 先 OpenAI，再 Gemini

`linecue_config status` 只显示本机来源和交付设置，不能证明授权有效。按顺序检查，**每次只引导当前一步，等用户完成再继续**。已配置且检查通过就跳过。可以只配一家、两家都配或稍后补。明确跳过某家后不再追问。安装期间不选默认服务、不问音色、不发送书稿。

1. **OpenAI**。缺失时问「你已经有 OpenAI API Key 吗？如果保存在这台电脑上，告诉我文件位置或平时怎么调用就行。也可以现在创建，或跳过 OpenAI。请不要把 Key 发到聊天里。」
2. **Gemini**。完成或跳过 OpenAI 后，同样询问 Gemini API Key。用户已有指定配置范围时遵循该范围。Google Drive 授权与 Gemini Key 互相独立。

每家分别处理，以下命令中的 `openai` 可换成 `gemini`。

- **已有配置**。优先使用当前进程的 `OPENAI_API_KEY` 或 `GEMINI_API_KEY`。有专用密钥启动器时沿用用户指定的方式启动检查和后续生产。不要枚举环境变量、搜索私人目录或复制其他应用的登录令牌。
- **用户指定文件**。直接用 `linecue_config link openai "/用户指定的文件"`。支持含对应变量的简单 .env 和单行密钥文件。只保存文件引用。不要打印、执行、上传文件或将文件内容送入模型。环境变量优先，若与指定来源冲突先解决来源问题。其他格式请用户在下述本机隐藏输入框录入。
- **还没有 Key**。先用浏览器打开当前服务的官方页面。无法操作浏览器时提供对应链接。只引导用户执行眼前一步，用户自行登录、验证、领取权益和复制密钥。不要观察、截图或读取显示密钥的页面，不索取密码、验证码或剪贴板内容。
  - OpenAI 先打开 [API Keys](https://platform.openai.com/api-keys)，选择有额度的项目，创建密钥。需领取订阅权益时按 [官方说明](https://developers.openai.com/api/docs/guides/chatgpt-api-credits) 引导关联目标组织。
  - Gemini 先打开 [Google AI Studio 的 API Keys](https://aistudio.google.com/api-keys)，选择或导入 Google Cloud 项目，再为该项目创建 Gemini API Key。需要时按 [项目说明](https://ai.google.dev/gemini-api/docs/api-key) 和 [开发者赠金说明](https://developers.google.com/profile/help/benefits) 引导用户核对关联的结算账号。整书需要项目支持 [Batch](https://aistudio.google.com/docs/batch-api)，仅能试听时说明限制。不统一要求充值、绑卡或授予 Cloud 管理权限，不代用户开通计费。
- **本机输入**。在用户准备好后执行 `linecue_config enter openai`。macOS 会弹出隐藏输入框。Windows 或 Linux 由 Agent 在用户可直接操作的独立本机终端打开该命令，用户自行输入。不要把密钥放在聊天、命令参数、脚本、仓库或 Agent 的交互记录里。新密钥存入系统凭据库的 LineCue Producer 项，凭据库不可用时引导解锁或关联用户自己的文件。替换已有密钥前确认用户要更新。
- **逐家检查**。用 `linecue_config check openai` 检查本机可读。说明将向对应服务查询模型元数据，执行 `linecue_config probe openai`。只发鉴权和模型查询，不合成、不上传。成功只表示模型可见。401 检查密钥，403/404 检查项目及模型查询权限，429 检查频率和额度。模型查询受限时如实标注未验证，不自动换服务或重新生成 Key。引导修复后重查该项。

## 2. Google Drive

先看 `linecue_config status` 的 `delivery`。已选本机且用户没要求更改时跳过。若未配置，问「成品要同步到 Google Drive 的私人书架，还是先留在这台电脑？」选择本机就执行 `linecue_config local`。选择 Drive 时按顺序操作：

1. 检查 [Google Drive 桌面版](https://www.google.com/drive/download/)，缺失则协助安装、打开，由用户登录。定位本机同步目录。
2. 检查当前 Agent 的 Google Drive 插件或连接器，缺失则引导连接，由用户在 Google 授权页完成授权。只需读取云端目录和文件元数据。不要索取 OAuth 令牌或要求配置 iOS OAuth 客户端。
3. 按 [交付核验](drive.md) 用连接器读取账号、书架目录和元数据，与桌面客户端交叉检查。优先找私人「电子书」文件夹。多个账号、共享目录或同名冲突时请用户指定私人目录。确实缺少书架时经用户同意在同步目录建空文件夹，等云端可见。
4. 确认唯一匹配后执行 `linecue_config drive "/本机同步目录/电子书" "云端书架ID"`。仅保存关联，不能代替云端核验。缺客户端、连接器或权限时说明哪一步未完成，允许先用本机。未经选择不改已有交付方式。

## 3. 收尾并衔接制作

再次执行 `linecue_config status`。设置保存在用户目录的 `~/.config/linecue/settings.json`，不含密钥值。向用户简报运行环境、两家密钥各自的检查结果和书架状态。不要输出私人路径、账号、密钥或云端 ID。两家都缺失时说明目前只能本地解析。缺一项不能掩盖已完成的部分。未验证语音、额度或云端交付就不声称通过。

用户已经提供 EPUB 并要求制作时，立即按 [SKILL.md](../SKILL.md) 解析，之后再问这本书用哪家朗读。只有安装请求时告诉用户「现在可以把 EPUB 发给我了」，到此结束。
