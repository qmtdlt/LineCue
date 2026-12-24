"""Group unsynthesized fragments for Gemini Batch without rekeying existing work."""

from pathlib import Path

from jobs import digest, fragments, read

MAX_CHARS = 600


def transcript(cues: list[dict], *, legacy=False) -> str:
    """Preserve paragraph breaks inside one TTS request."""
    text = []
    for i, cue in enumerate(cues):
        if i and cue["paragraphId"] != cues[i - 1]["paragraphId"]:
            text.append("\n")
        elif i and not legacy and cue["speechText"].lstrip("“‘\"'(")[:1].isascii():
            text.append(" ")
        text.append(cue["speechText"])
    return "".join(text)


def _reserved(job, key, cues):
    """Only old numeric keys affect grouping. Never merge a previous attempt."""
    path = job / "parts" / f"{key}.json"
    wav = path.with_suffix(".wav")
    entry = read(path) if path.is_file() else {"attempts": 0}
    if "boundaries" in entry and [b["id"] for b in entry["boundaries"]] != [c["id"] for c in cues]:
        raise ValueError(f"{key} 已有时间轴与正文不一致")
    cached = "sha256" in entry or "boundaries" in entry or wav.exists()
    if cached and (not wav.is_file() or entry.get("sha256") != digest(wav)):
        raise ValueError(f"{key} 缓存音频缺失、未校验或已变化")
    return entry != {"attempts": 0}


def build(job: Path, plan: dict) -> list[list[tuple[str, list[dict]]]]:
    """Pack whole legacy fragments within each section. Exclude added newlines from the cap."""
    chapters = []
    for number, chapter in enumerate(plan["chapters"], 1):
        parts = []
        chapters.append(parts)
        batch_number = count = 0
        pending = []
        for seq, cues in enumerate(fragments(chapter), 1):
            key = f"{number:02d}-{seq:05d}"
            if _reserved(job, key, cues):
                parts.append((key, cues))
                pending = []
                continue
            size = sum(len(cue["speechText"]) for cue in cues)
            if size > MAX_CHARS:
                raise ValueError(f"{key} 朗读稿超过批量片段长度上限")
            if (
                not pending
                or count + size > MAX_CHARS
                or pending[-1]["subsectionId"] != cues[0]["subsectionId"]
            ):
                batch_number += 1
                pending = []
                count = 0
                parts.append((f"{number:02d}-b{batch_number:05d}", pending))
            pending.extend(cues)
            count += size
    return chapters
