"""Read-only listening shortlist and usage breakdown before Drive cleanup."""

import argparse
import json
import statistics
import wave

import jobs


def _count(groups, group, entry):
    totals = groups.setdefault(group, {"count": 0})
    totals["count"] += 1
    counters = {
        k: v
        for k, v in entry.get("usage", {}).items()
        if k.endswith("_tokens") and type(v) in (float, int)
    }
    if not counters:
        totals["missingUsage"] = totals.get("missingUsage", 0) + 1
    elif not (
        {"total_input_tokens", "total_output_tokens"} <= counters.keys()
        or {"input_tokens", "output_tokens"} <= counters.keys()
    ):
        totals["partialUsage"] = totals.get("partialUsage", 0) + 1
    for key, value in counters.items():
        totals[key] = totals.get(key, 0) + value


def review(job):
    state = jobs.state_of(job)
    if state["phase"] not in {"ready", "staged", "published"}:
        raise ValueError("请在全书本地生成后、第二轮云端核验前检查")
    if jobs.digest(job / "plan.json") != state["planDigest"]:
        raise ValueError("朗读计划发生变化，无法核对")
    plan = jobs.read(job / "plan.json")
    lengths = {c["id"]: len(c["speechText"]) for ch in plan["chapters"] for c in ch["cues"]}
    usage, parts = {}, []
    for entry in state["previews"].values():
        _count(usage, entry.get("provider", "openai") + ":preview", entry)
    for path in sorted((job / "parts").glob("*.json")):
        entry = jobs.read(path)
        wav = path.with_suffix(".wav")
        # A quota stop can leave an unused standard slot. Batch regrouped its cues.
        if "batch" in state and entry == {"attempts": 0} and not wav.exists():
            continue
        if not entry.get("boundaries") or jobs.digest(wav) != entry.get("sha256"):
            raise ValueError(f"{path.stem} 时间轴缺失或音频已改变")
        with wave.open(str(wav), "rb") as audio:
            seconds = audio.getnframes() / audio.getframerate()
        if seconds <= 0:
            raise ValueError(f"{path.stem} 音频时长无效")
        try:
            chars = sum(lengths.pop(span["id"]) for span in entry["boundaries"])
        except KeyError:
            raise ValueError(f"{path.stem} 句子重复或不在朗读计划中") from None
        parts.append(
            {
                "key": path.stem,
                "chars": chars,
                "seconds": round(seconds, 3),
                "charsPerSec": round(chars / seconds, 3),
            }
        )
        # A migrated job can contain both standard and Batch audio, even with numeric keys.
        mode = "batch" if entry.get("received") else "standard"
        _count(usage, state["provider"] + ":" + mode, entry)
    if lengths or not parts:
        raise ValueError("片段未覆盖全书，请检查任务目录")
    parts.sort(key=lambda part: part["charsPerSec"])
    return {
        "partCount": len(parts),
        "medianCharsPerSec": statistics.median(p["charsPerSec"] for p in parts),
        "parts": parts,
        "usage": usage,
    }


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description="只读列出语速两端的片段和分组用量")
    parser.add_argument("job")
    parser.add_argument("--all", action="store_true", help="显示全部片段，默认列出最慢和最快各五段")
    args = parser.parse_args()
    try:
        report = review(jobs.location(args.job))
    except (ValueError, KeyError, OSError, EOFError, wave.Error) as exc:
        parser.exit(1, f"检查未完成 · {exc}\n")
    if not args.all and report["partCount"] > 10:
        report["parts"] = report["parts"][:5] + report["parts"][-5:]
    print(json.dumps(report, ensure_ascii=False, indent=2))
