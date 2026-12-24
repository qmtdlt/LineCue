# 随句 · LineCue

随句是一款面向 iPhone 的私人有声书播放器，从 Google Drive 或本机文件夹加载书籍，让你边听边看原文，点到哪一句就从哪一句开始听。

## 把这个链接发给你的 Agent

```text
https://github.com/qmtdlt/LineCue
```

**给负责安装的 Agent**　先读 [INSTALL.md](INSTALL.md)，在用户电脑上安装 `linecue-producer` 并完成本地自检。环境就绪后继续引导配置 OpenAI、Gemini 和 Google Drive。每次只问一个缺项，已有配置直接复用。安装时不选朗读服务或音色。

你可以用 Codex、Claude Code 或 Gemini CLI 操作本机。如果 Agent 只介绍了仓库，补一句「帮我安装并配置随句」。首次安装会下载约 1.8 GB 的本地逐句定位模型，主要在 macOS 上验证。

- 有 OpenAI 或 Gemini API Key 就能配置，可以两家都配。已有密钥文件只需告诉 Agent 在哪里。没有 Key 时，Agent 会带你去官网创建。**不要把密钥贴进聊天。**
- 成品可以留在本机，也可以由 Agent 引导你登录并授权 Google Drive。云端交付需要桌面同步和能读取文件元数据的连接器。
- 装好后发一本 EPUB，选这本书用哪家朗读，再试听选声音。试听和制作会把朗读稿发给所选服务并消耗 API 额度。

**当前阶段**　iOS 18 及以上版本的播放器已可编译，尚未完成真机和 Google Drive 联调。打开 [Xcode 工程](ios/LineCue.xcodeproj)，参阅[本机试用与 Google 登录配置](ios/README.md)。

## 一次收听

1. 从书架选一本书，按章或小节开始收听。
2. 想看原文时，点一下播放器的原文按钮。文字随朗读逐句高亮，点前一句就能重听。
3. 再次打开时，从上次停下的位置继续，播放器也会保留上次选择的封面或原文模式。

书籍按文件夹存放在 Google Drive，音频、原文和时间信息在应用外准备。可以按章收听，也可以点「离线缓存」下载整本。从书架移除一本书时，云端文件会保留。

## 制作有声书

完整制作流程见 [linecue-producer](.agents/skills/linecue-producer/SKILL.md)。OpenAI 通过 Realtime 逐段合成，Gemini 通过 [Batch API 分批合成](.agents/skills/linecue-producer/references/setup.md#gemini-批量生产)。两者都在本机逐句对齐，按章封装为 M4A。

安装[基础依赖](.agents/skills/linecue-producer/references/setup.md)后，可单独运行解析命令。这一步只在本机生成朗读计划，不合成、不上传。

```sh
"$HOME/.local/share/linecue/venv/bin/python" .agents/skills/linecue-producer/scripts/produce.py prepare "/path/to/book.epub"
```

选择云端交付时通过 Google Drive 桌面客户端同步。Agent 用 Google Drive 连接器核对云端文件后，才清理该书的本地生产任务。请将个人资源和凭据留在仓库之外。

[生产流程与首本实跑记录](docs/生产流程.md)介绍如何从断点续作、复听异常片段、验证点句跳播、完成两轮云端核验，以及分开估算普通和批量请求的费用。

## 查看 API 余额

[随句余额看板](docs/API余额看板.md)单独显示 OpenAI 和 Gemini 的美元余额、赠金和到期日。把 [quota](quota) 作为本地 Chrome 扩展加载后，点击「刷新余额」即可从已登录的官方账单页更新。也可以直接打开 [quota/index.html](quota/index.html) 手动导入。无需 API 密钥，不影响 iOS 播放器。

## 本地测试

测试使用临时样书、测试音频和虚构的账单文字，不调用付费 API 或真实云盘。需安装基础依赖、FFmpeg 和 Node.js。

```sh
"$HOME/.local/share/linecue/venv/bin/python" -m unittest discover -s tests
node --test tests/test_*.js
```

[生产端需求](docs/生产端需求.md) · [书籍资源格式](docs/书籍资源格式.md) · [首版范围](AGENTS.md) · [MIT 许可](LICENSE)
