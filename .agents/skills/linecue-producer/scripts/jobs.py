"""Private, resumable jobs. Only generated IDs are ever used as path components."""

import hashlib
import json
import os
import re
import shutil
import tempfile
from pathlib import Path

import epub
from filelock import FileLock

HOME = Path(os.environ.get("LINECUE_HOME", "~/.linecue-producer")).expanduser().resolve()
LEGACY_MODEL = "gpt-realtime-2.1-mini"


def digest(path, algorithm="sha256"):
    with path.open("rb") as stream:
        return hashlib.file_digest(stream, algorithm).hexdigest()


def read(path):
    return json.loads(path.read_text(encoding="utf-8"))


def save(path, data):
    path.parent.mkdir(parents=True, exist_ok=True)
    tmp = path.with_suffix(".tmp")
    with tmp.open("w", encoding="utf-8") as f:
        json.dump(data, f, ensure_ascii=False, indent=2, allow_nan=False)
        f.flush()
        os.fsync(f.fileno())
    tmp.replace(path)


def location(job_id):
    if not re.fullmatch("[a-f0-9]{20}", job_id):
        raise ValueError("无效任务 ID")
    path = HOME / job_id
    if path.is_symlink():
        raise ValueError("任务目录不能为符号链接")
    return path


def lock(job):
    return FileLock(str(job) + ".lock", timeout=0)


def prepare(source):
    if not source.is_file():
        raise ValueError("请提供可读取的 EPUB 文件")
    HOME.mkdir(mode=0o700, parents=True, exist_ok=True)
    sha = digest(source)
    job = location(sha[:20])
    with lock(job):
        if job.exists():
            return status(job)
        with tempfile.TemporaryDirectory(dir=HOME) as tmp:
            work = Path(tmp) / "job"
            release = work / "release"
            release.mkdir(parents=True)
            book = release / "source.epub"
            shutil.copyfile(source, book)
            if digest(book) != sha:
                raise ValueError("复制期间 EPUB 发生变化")
            plan = epub.parse_epub(book, release / "cover.jpg")
            plan["title"] = plan["title"] or source.stem
            validate_plan(plan)
            save(work / "plan.json", plan)
            save(work / "review.json", pronunciation_review(plan))
            save(
                work / "state.json", {"source": sha, "phase": "prepared", "previews": {}, "voice": None}
            )
            work.rename(job)
    return status(job)


def state_of(job):
    state = read(job / "state.json")
    if state["source"][:20] != job.name:
        raise ValueError("任务标识不一致")
    # Jobs made before provider selection used exactly this OpenAI model.
    if state.get("voice") and "provider" not in state:
        state.update(provider="openai", model=LEGACY_MODEL)
    return state


def validate_plan(plan):
    if not plan["title"].strip() or not plan["chapters"]:
        raise ValueError("书名或正文为空，请检查 EPUB")
    ids = set()
    for ch in plan["chapters"]:
        if not ch["cues"]:
            raise ValueError("章节缺少正文")
        for obj in [ch, *ch["subsections"], *ch["cues"]]:
            if not obj["id"] or obj["id"] in ids:
                raise ValueError("标识为空或重复")
            ids.add(obj["id"])
        sections = {s["id"] for s in ch["subsections"]}
        if {c["subsectionId"] for c in ch["cues"] if c["subsectionId"]} != sections:
            raise ValueError("正文与小节不匹配")
        for cue in ch["cues"]:
            original, speech = cue["originalText"], cue["speechText"]
            if not original.strip() or not speech.strip() or len(speech) > 420:
                raise ValueError(f"请检查空句或过长句 {cue['id']}")
            cue["charMap"] = epub.char_map(original, speech)


def pronunciation_review(plan):
    """Surface ambiguous numeric names, ranges and units without guessing a reading."""
    pattern = re.compile(
        r"(?<![0-9])(?:19|20)[0-9]{2}(?![0-9年月日元块万米])|[0-9][-－:：/][0-9]|[a-zA-Z][0-9]|[0-9][a-zA-Z]"
    )
    return [
        {key: cue[key] for key in ("id", "originalText", "speechText")}
        for chapter in plan["chapters"]
        for cue in chapter["cues"]
        if pattern.search(cue["originalText"])
    ]


def fragments(chapter):
    batch, count = [], 0
    for cue in chapter["cues"]:
        length = len(cue["speechText"])
        if batch and (
            count + length > 320
            or batch[-1]["paragraphId"] != cue["paragraphId"]
            or batch[-1]["subsectionId"] != cue["subsectionId"]
        ):
            yield batch
            batch, count = [], 0
        batch.append(cue)
        count += length
    if batch:
        yield batch


def language_hint(plan):
    """Script counts help the reader choose. Latin text alone need not be English."""
    han = latin = 0
    for chapter in plan["chapters"]:
        for cue in chapter["cues"]:
            text = cue["originalText"]
            han += len(re.findall(r"[\u3400-\u9fff]", text))
            latin += len(re.findall(r"[a-zA-Z]+", text))
    return {
        "declared": plan.get("declaredLanguages", []),
        "hanCharacters": han,
        "latinWords": latin,
    }


def status(job):
    state, plan = state_of(job), read(job / "plan.json")
    batch = state.get("batch")
    chapters = [
        {
            "title": c["title"],
            "sections": len(c["subsections"]),
            "subsections": [sec["title"] for sec in c["subsections"]],
            "sentences": len(c["cues"]),
            "fragments": batch["counts"][i] if batch else len(list(fragments(c))),
        }
        for i, c in enumerate(plan["chapters"])
    ]
    return {
        "job": job.name,
        "path": str(job),
        "title": plan["title"],
        "author": plan["author"],
        "languageHint": language_hint(plan),
        "phase": state["phase"],
        "provider": state.get("provider"),
        "model": state.get("model"),
        "voice": state["voice"],
        "chapters": chapters,
        **(
            {
                "batches": [
                    {
                        "count": len(t["keys"]),
                        "status": t["status"],
                        "remote": t.get("remote"),
                        "stats": t.get("stats", {}),
                    }
                    for t in batch["jobs"]
                ]
            }
            if batch
            else {}
        ),
        "warnings": plan.get("warnings", []),
        "reviewCount": len(pronunciation_review(plan)),
        **{
            k: state[k]
            for k in ("lastPreview", "progress", "destination", "usage", "bytes", "durationSec")
            if k in state
        },
    }
