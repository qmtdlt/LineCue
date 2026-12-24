// Check connector metadata contract without access to a real Drive account.
const assert = require("node:assert/strict");
const fs = require("node:fs");
const path = require("node:path");
const test = require("node:test");

const source = fs.readFileSync(path.join(__dirname, "../.agents/skills/linecue-producer/scripts/check-drive.js"), "utf8");
const check = eval("(" + source + ")");
const args = {shelfId: "shelf", folderName: "测试书", paths: ["audio/01.m4a"]};

function drive(mutate = () => {}) {
  const folder = "application/vnd.google-apps.folder";
  const entries = {
    root: {id: "root", title: "测试书", mime_type: folder, parent_ids: ["shelf"]},
    audio: {id: "audio", title: "audio", mime_type: folder, parent_ids: ["root"]},
    file: {id: "file", title: "01.m4a", mime_type: "audio/mp4", size: "22", md5_checksum: "abc", parent_ids: ["audio"]},
  };
  mutate(entries);
  return {
    async mcp__codex_apps__google_drive_list_folder({url}) {
      const parentId = url.split("/").pop();
      const files = Object.values(entries).filter(f => f.parent_ids.includes(parentId));
      return {structuredContent: {files}};
    },
    async mcp__codex_apps__google_drive_get_file_metadata({fileId}) {
      return {structuredContent: entries[fileId]};
    }
  };
}

test("verifies the exact folder path and checksum", async () => {
  const report = await check(drive(), args);
  assert.deepEqual(report, {folderId: "root", folderName: "测试书",
    files: [{id: "file", path: "audio/01.m4a", size: "22", md5: "abc"}]});
});

test("rejects ambiguous, misplaced and unavailable files", async () => {
  for (const change of [
    entries => {entries.copy = {...entries.file, id: "copy"};},
    entries => {entries.file.parent_ids = ["root"];},
    entries => {entries.file.trashed = true;},
    entries => {delete entries.file.md5_checksum;},
    entries => {delete entries.audio;}
  ]) await assert.rejects(check(drive(change), args));
});
