# 随句 iOS

用 Xcode 打开 [LineCue.xcodeproj](LineCue.xcodeproj)，选择 `LineCue` 方案，运行到 iOS 18 或更高版本的 iPhone。真机需在 **Signing & Capabilities → Team** 选择自己的开发团队。当前 Bundle ID 为 `com.qmtdlt.LineCue`。Git 中的工程可直接打开，只有修改 [project.yml](project.yml) 或新增源文件时才需要在本目录执行 `xcodegen generate`。

## 不登录 Google 也能试用

- **试听样书**。在本机 Debug 构建配置了样书目录且首次打开时本机书架为空，App 会显示《岛上》和《山间来信》。切换书源后，可以从「云端与缓存 → 试听样书」回来。Release 构建不包含样书。
- **自己的书**。点书架右上角的齿轮，选「从『文件』选择书架」，选择包含多本书的上级文件夹，或直接选择含有 `book.json` 的单本书文件夹。也可以把各本书的文件夹放进「我的 iPhone → 随句」，在「云端与缓存」切回本机并点「立即同步」。只读取有 `book.json` 的 [v1 成品](../docs/书籍资源格式.md)。

### 几个适合试听的位置

| 操作 | 预期结果 |
| --- | --- |
| 打开《岛上》，在「目录」点第一章的「旧码头」 | 跳过引言，从“我赶到码头时”开始 |
| 在同一章点「海面上的灯」 | 从“太阳落进海里的时候”开始。两节使用同一个 M4A |
| 点「原文」，再点“他把每只瓜都敲了一遍。” | 回到该句开头播放。手动滚动后可点「回到当前句」恢复跟随 |
| 暂停，换到《山间来信》，再回《岛上》 | 两本书分别续听，原文模式沿用 |
| 设置睡眠定时「本章结束」并听完第一章 | 停在章尾，再点播放进入第二章 |
| 从「···」移除，刷新后从「云端与缓存」恢复 | 书籍重新出现，进度不丢失 |

在 iPhone 上还需验证锁屏、控制中心、耳机断开、后台跨章，以及长章首、中、尾点句是否截字。本地样书不能验证 Google Drive 断网行为。

### 重新生成两本样书

样书目录在仓库外，可随时重建。用安装过[生产端基础依赖](../.agents/skills/linecue-producer/references/setup.md)的 Python，在仓库根目录执行以下命令。目标目录须尚不存在。脚本用 macOS 的 Tingting 逐句朗读，按实际采样数计时，调用生产端的 FFmpeg 封装逻辑，不使用在线语音服务。

```sh
"$HOME/.local/share/linecue/venv/bin/python" ios/Tools/make_sample.py /tmp/LineCue-Preview-01
```

在不纳入 Git 的 `ios/Local.xcconfig` 中设置样书目录，重新构建 Debug。仅使用上面脚本生成的目录。

```xcconfig
LINECUE_SAMPLE_DIR = /private/tmp/LineCue-Preview-01
```

## Google Drive

在自己的 Google Cloud 项目启用 Drive API，创建与应用 Bundle ID 一致的 iOS OAuth 客户端，配置测试用户及授权范围。根据 [Google 登录配置文档](https://developers.google.com/identity/sign-in/ios/start-integrating)，把客户端 ID 和反向 URL Scheme 填进同一份 `ios/Local.xcconfig`。保留已有样书设置即可。应用不需要客户端密钥。示例中的占位值需替换为实际配置。

```xcconfig
GOOGLE_CLIENT_ID = YOUR_ID.apps.googleusercontent.com
GOOGLE_REVERSED_CLIENT_ID = com.googleusercontent.apps.YOUR_ID
```

重新构建，打开「云端与缓存 → 连接 Google Drive」，登录后进入「电子书」，点「将『电子书』设为书架」。如果选中含有 `book.json` 的单本书文件夹，书架只显示这一本。下一次启动从本机恢复上次的目录和清单，点刷新按钮或下拉刷新获取更新。

[Google 的 drive.readonly 权限](https://developers.google.com/workspace/drive/api/guides/api-specific-auth)允许查看和下载账号可访问的所有 Drive 文件，范围大于选定目录。随句通过文件夹选择器浏览目录，只在选定书架下扫描书籍、下载资源。没有上传、重命名或删除云端文件的请求。当前从「我的云端硬盘」进入，跳过快捷方式和回收站。

## 缓存与版本

- 书架先检查清单、文件清单和封面。首次播放一章需等该章的原文和音频完整下载并校验。长章和弱网换章可能需要等待。
- 「离线缓存」将一整本书的音频和原文存入本机。全部验证通过才显示「已缓存」。中途取消会丢弃本次整书下载，系统也可能回收临时章节。保持书源连接即可从已保存的书架离线收听。
- 旧版 Drive 书架没有文件校验值，首次缓存时会先刷新书架。Drive 提供 SHA-256 时，随句核对书架、下载文件和云端当前内容，只有版本号变化时仍可继续缓存。没有校验值的文件仍要求版本号一致。
- 清理当前书的缓存会要求先停播。「清理全部缓存」覆盖此前选过的目录，保留收听位置和源文件。
- 进度和隐藏记录跟随书籍 ID。相同 ID 继续按章节 ID、章内秒数恢复，找不到原章节则从首章开始。文件被替换或内容变更后要重新缓存。重新打包 EPUB 产生新书籍 ID 时，不自动迁移旧进度。
- 缺少逐句时间轴的旧书，如果章节 JSON 仍有 `id`、`title`、`durationSec`、`subsections` 和非空字符串数组 `plainParagraphs`，可手动滚动阅读。缺原文、时间轴越界或重叠会报错。生产端 v1 正常输出带时间的 `cues`。
