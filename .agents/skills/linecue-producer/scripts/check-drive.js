// Read-only bridge for Codex functions.exec. Never fall back to the local filesystem.
async function checkDrive(tools, {shelfId, folderName, paths}) {
  const folderType = "application/vnd.google-apps.folder";
  const fields = "id,name,parents,size,md5Checksum,trashed,mimeType";
  const children = new Map();

  async function lookup(parentId, title, folder) {
    if (!children.has(parentId)) {
      const url = "https://drive.google.com/drive/folders/" + encodeURIComponent(parentId);
      const result = await tools.mcp__codex_apps__google_drive_list_folder({url, top_k: 1000});
      const list = result.structuredContent?.files;
      if (!list || list.length >= 1000) throw Error("目录列表可能不完整，请逐项核实");
      children.set(parentId, list);
    }
    const matches = children.get(parentId).filter(f => f.title === title);
    if (matches.length !== 1) throw Error("等待同步或检查重名文件 · " + title);
    const fileId = matches[0].id;
    const result = await tools.mcp__codex_apps__google_drive_get_file_metadata({fileId, fields});
    const f = result.structuredContent;
    if (!f || f.id !== fileId || f.title !== title || f.trashed === true ||
        !f.parent_ids?.includes(parentId) || (f.mime_type === folderType) !== folder)
      throw Error("云端路径未核实 · " + title);
    return f;
  }

  const root = await lookup(shelfId, folderName, true);
  const dirs = new Map();
  const files = [];
  for (const path of paths) {
    const parts = path.split("/");
    const base = parts.pop();
    let parent = root.id;
    for (const part of parts) {
      if (!dirs.has(part)) dirs.set(part, (await lookup(parent, part, true)).id);
      parent = dirs.get(part);
    }
    const f = await lookup(parent, base, false);
    if (!f.md5_checksum || !f.size) throw Error("缺少校验数据 · " + path);
    files.push({id: f.id, path, size: f.size, md5: f.md5_checksum});
  }
  return {folderId: root.id, folderName, files};
}
