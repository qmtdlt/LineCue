# 桌面同步和两轮核验

先按[账号与书架配置](configure.md)读取已保存的本机同步路径和云端书架 ID，重新确认当前授权与目录一致。制作前使用 Google Drive 插件的 get_profile 和 list_folder 确认同一账号及私人书架，记下「电子书」文件夹 ID。对照 Google Drive 桌面客户端的实际同步路径。检查同名书籍、共享状态和路径冲突，不向共享位置发送私人书籍。未登录或有多个无法区分的账号时请用户指定。旧 MP3 可以保留，同名资源冲突时停下，不删除或覆盖。

首次付费调用前，若目标目录已有 `book.json`，比对其 `id`、既有交付回执及原 EPUB。匹配时先核对已有成品，除非用户要求重制，否则不重复合成。目录同名而 ID 不同不能覆盖。用户自行移除的旧文件无需补回，核验范围以本次交付清单为准。

只问进度时用 `status`。恢复交付前先确认 `destination` 与原账号、目录一致。再次 `stage` 可能补写缺失素材，`verify` 会发布清单或清理任务。

1. 本地阶段 ready 后运行 `linecue_produce stage ID --shelf "/本机同步路径/电子书"`。可用 `--folder` 指定实际书籍文件夹名称。stage 输出 destination 和 verify 列表。只写素材，不写清单。已 staged 或 published 时用同一命令获取当前应核验的列表。
2. 等待桌面同步。下例适用于 Codex。其他 Agent 使用已授权的等效连接器，逐项核对父目录、重名、文件 ID、大小与 MD5，按 `scripts/check-drive.js` 输出的数据结构传给 `verify`。没有对应能力时停止云端交付，保留本地成品。用插件重新枚举书籍及子目录，逐文件读元数据。用仓库内的 `scripts/check-drive.js` 调用插件，输入 shelfId、destination 最后一级目录名 folderName 和 stage 输出的 verify 路径列表 paths。只加载经过审阅的 Skill 辅助脚本。示例在 Codex 的 functions.exec 内运行，替换实际路径和参数，切勿对书籍或云端内容求值。

```js
const src = await tools.exec_command({cmd:"cat scripts/check-drive.js", workdir:skillDir})
if (src.exit_code !== 0) throw Error("无法读取核验工具")
const check = eval("(" + src.output + ")")
const report = await check(tools, {shelfId, folderName, paths})
if (!/^[0-9a-f]{20}$/.test(job)) throw Error("无效任务 ID")
const cmd = '"$HOME/.local/share/linecue/venv/bin/python" scripts/produce.py verify ' + job
const result = await tools.exec_command({workdir:skillDir,
  cmd: cmd + " <<'LINECUE_METADATA'\n" + JSON.stringify(report) + "\nLINECUE_METADATA"})
text(result)
```

3. `verify` 仅接受来自插件的新鲜核验数据。第一次通过后发布 `book.json` 并返回 published 和新的 verify 列表。再次等待同步，替换 paths，重新执行完整的第 2 步。第二次通过才会输出 verified，并删除该任务的私有工作目录。终端中的 JSON 输入不能自行证明来源，绝不可从本机文件生成该报告。
4. 未同步、漏件、重名或大小及 MD5 不匹配时等待后再核验。多次仍不一致时停止并报告，不循环重传或清理。若插件限制或截断列举，先用插件逐项核对文件的唯一性、父目录、名称、大小和 MD5。大文件也用客户端同步，无需经插件上传。缺少可靠核验信息时保留本地任务。

`verified` 只出现在第二轮成功返回值中。用其中的 `job`、`url`、`files`、`bytes` 和 `durationSec` 给出交付回执，结合清理前的[分组用量](quality.md)说明成本。不要再引用临时试听路径。日后查验时核对回执和 Drive 成品，单凭清单存在无法证明第二轮通过。
