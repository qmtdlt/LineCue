"""Desktop sync with two independent Drive inventories. No cloud credentials here."""

import os
import re
import shutil
from pathlib import Path

import jobs
from jobs import digest, read, save, state_of


def inventory(job):
    release = job / "release"
    book = read(release / "book.json")
    names = ["source.epub", "book.json"]
    if book["coverFile"]:
        names.append("cover.jpg")
    for i in range(1, len(book["chapters"]) + 1):
        names.extend((f"audio/{i:02d}.m4a", f"text/{i:02d}.json"))
    files = {}
    for name in names:
        path = release / name
        if not path.is_file() or path.stat().st_size == 0 or not path.resolve().is_relative_to(release):
            raise ValueError(f"待发布文件不可用 {name}")
        files[name] = {"size": path.stat().st_size, "md5": digest(path, "md5")}
    return files


def folder_name(title):
    # Never interpret EPUB metadata as a path.
    clean = re.sub(r'[\\/:*?"<>|\x00-\x1f]', "_", title).strip(" .")[:72].rstrip(" .")
    if not clean or clean in (".", ".."):
        raise ValueError("请提供有效的书籍目录名")
    return clean


def child(parent, name):
    path = parent / name
    if path.is_symlink() or path.resolve() != path:
        raise ValueError(f"拒绝写入链接 {name}")
    return path


def target(folder, name):
    path = folder
    for component in name.split("/"):
        path = child(path, component)
    return path


def identical(path, expected):
    return (
        path.is_file()
        and path.stat().st_size == expected["size"]
        and digest(path, "md5") == expected["md5"]
    )


def copy_new(job, folder, name, expected):
    dest = target(folder, name)
    dest.parent.mkdir(exist_ok=True)
    if not dest.exists():
        # Exclusive create is also supported by Drive virtual filesystems without hard links.
        with (job / "release" / name).open("rb") as source, dest.open("xb") as out:
            shutil.copyfileobj(source, out, 1024 * 1024)
            out.flush()
            os.fsync(out.fileno())
    if not identical(dest, expected):
        raise ValueError(f"目标文件不同，未覆盖 {name}")


def stage(job, shelf, name=None):
    state = state_of(job)
    if state["phase"] not in {"ready", "staged", "published"}:
        raise ValueError("全书尚未完成")
    shelf = shelf.expanduser().resolve(strict=True)
    if not shelf.is_dir() or shelf.is_relative_to(jobs.HOME):
        raise ValueError("请指定任务区之外的同步书架目录")
    folder = child(shelf, folder_name(name or read(job / "release/book.json")["title"]))
    if jobs.HOME.is_relative_to(folder):
        raise ValueError("同步目录不能包含任务区")
    if state.get("destination", str(folder)) != str(folder):
        raise ValueError("当前任务已经绑定其他同步目录")
    files = inventory(job)
    if files != state["files"]:
        raise ValueError("成品已改变，不能同步")
    folder.mkdir(exist_ok=True)
    for key, expected in files.items():
        dest = target(folder, key)
        if dest.exists() and (
            not identical(dest, expected) or (key == "book.json" and state["phase"] == "ready")
        ):
            raise ValueError(f"已有同名资源，未覆盖 {key}")
    for key, expected in files.items():
        if key != "book.json":
            copy_new(job, folder, key, expected)
    state["destination"] = str(folder)
    if state["phase"] == "ready":
        state["phase"] = "staged"
    save(job / "state.json", state)
    return pending(state)


def pending(state):
    return {
        "phase": state["phase"],
        "destination": state["destination"],
        "verify": [key for key in state["files"] if key != "book.json" or state["phase"] == "published"],
    }


def verify(job, evidence):
    """Consume metadata captured by Codex, never derive evidence from the local sync folder."""
    state = state_of(job)
    if state["phase"] not in {"staged", "published"}:
        raise ValueError("请先同步完整书籍")
    folder = Path(state["destination"])
    folder_id = evidence["folderId"]
    if (
        not re.fullmatch(r"[A-Za-z0-9_-]+", folder_id)
        or state.get("folderId", folder_id) != folder_id
        or evidence["folderName"] != folder.name
    ):
        raise ValueError("云端目录不匹配")
    remote, ids = {}, set()
    for item in evidence["files"]:
        key = item["path"]
        if key in remote or not item["id"] or item["id"] in ids:
            raise ValueError("云端条目重复")
        ids.add(item["id"])
        remote[key] = {"size": int(item["size"]), "md5": item["md5"]}
    expected_keys = pending(state)["verify"]
    if set(remote) != set(expected_keys):
        raise ValueError("核验清单与待发布文件不匹配，保留任务")
    for key in expected_keys:
        expected = state["files"][key]
        if remote[key] != expected or not identical(target(folder, key), expected):
            raise ValueError(f"同步尚未完成或内容不同 {key}")
    if state["phase"] == "staged":
        if not identical(job / "release/book.json", state["files"]["book.json"]):
            raise ValueError("书籍清单已改变，已暂停发布")
        copy_new(job, folder, "book.json", state["files"]["book.json"])
        state.update(phase="published", folderId=folder_id)
        save(job / "state.json", state)
        return pending(state)

    result = {
        "phase": "verified",
        "job": job.name,
        "files": len(remote),
        "url": f"https://drive.google.com/drive/folders/{folder_id}",
        "bytes": state["bytes"],
        "durationSec": state["durationSec"],
        "usage": state["usage"],
    }
    if job.parent != jobs.HOME or job.is_symlink() or job.resolve() != job:
        raise ValueError("清理目录无效")
    shutil.rmtree(job)
    return result
