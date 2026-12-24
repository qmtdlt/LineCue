"""Assemble one chapter from aligned PCM fragments, preserving sample offsets."""

import json
import re
import struct
import subprocess
import tempfile
import wave
from pathlib import Path

RATE = 24_000
PARAGRAPH_PAUSE = RATE * 200 // 1000
SECTION_PAUSE = RATE * 650 // 1000


def _display_text(text):
    """Reflow XHTML source lines within a cue. Explicit breaks already split cues."""
    cjk = r"[\u3400-\u9fff、。！？：；，]"
    text = re.sub(rf"(?<={cjk})[ \t]*[\r\n]+[ \t]*(?={cjk})", "", text)
    return re.sub(r"[ \t]*[\r\n]+[ \t]*", " ", text)


def _seek_start(path, start, previous_end):
    """Keep a short quiet lead-in when the aligner lands inside the first syllable."""
    # A fresh recording cannot contain the preceding sentence. Some have
    # audible speech from frame zero even when alignment starts at 80 ms.
    if not previous_end and start <= RATE * 240 // 1000:
        return 0
    # A drawn-out initial syllable can exceed 400 ms. Search at most 540 ms
    # back, never past the midpoint of a gap between two sentences.
    # Prefer 100 ms of quiet (< -38 dBFS RMS in 20 ms windows). A breath
    # can end much closer to the first syllable, leaving only 60–80 ms.
    window = RATE // 50
    # The aligner can merge a trailing and leading homophone at the same
    # timestamp. Only reopen such a boundary across a confirmed quiet gap.
    if previous_end and start == previous_end and start >= 20 * window:
        with wave.open(str(path), "rb") as wav:
            wav.setpos(start - 20 * window)
            gap = wav.readframes(10 * window)
        if sum(s * s for (s,) in struct.iter_unpack("<h", gap)) < 10 * window * 410**2:
            return max(start - 15 * window, _seek_start(path, start, 0))
    lookback = (start - previous_end) // 2 if previous_end else start
    count = min(27, lookback // window)
    if count < 5:
        return start
    with wave.open(str(path), "rb") as wav:
        wav.setpos(start - count * window)
        samples = wav.readframes(count * window)
    quiet = 0
    best = 0
    fallback = start
    for i in range(1, count + 1):
        pos = (count - i) * window * 2
        block = samples[pos : pos + window * 2]
        power = sum(s * s for (s,) in struct.iter_unpack("<h", block))
        quiet = quiet + 1 if power < window * 410**2 else 0
        if quiet == 5:
            return start - i * window
        if quiet >= 3 and quiet > best:
            best = quiet
            fallback = start - i * window
        if i == 18 and best:
            # Only extend past 360 ms when no nearby pause was found.
            break
    return fallback


def _layout(chapter, parts):
    source = chapter["cues"]
    sections = {s["id"]: s["title"] for s in chapter["subsections"]}
    if len(sections) != len(chapter["subsections"]):
        raise ValueError("小节标识重复")
    cues, markers, plan = [], [], []
    offset = 0
    previous = None
    for path, spans in parts:
        if not spans or len(cues) + len(spans) > len(source):
            raise ValueError("音频与正文句数不符")
        with wave.open(str(path), "rb") as wav:
            if (wav.getframerate(), wav.getsampwidth(), wav.getnchannels()) != (RATE, 2, 1):
                raise ValueError("需要 24 kHz 16 位单声道 PCM WAV")
            frames = wav.getnframes()

        first = source[len(cues)]
        pause = 0
        if previous and previous["subsectionId"] != first["subsectionId"]:
            pause = SECTION_PAUSE
        elif previous and previous["paragraphId"] != first["paragraphId"]:
            pause = PARAGRAPH_PAUSE
        offset += pause
        plan.append((path, pause, frames))
        last_end = 0
        for span in spans:
            line = source[len(cues)]
            if line["id"] != span["id"]:
                raise ValueError("时间轴与正文顺序不符")
            start, end = (round(span[key] * RATE) for key in ("startSec", "endSec"))
            if not last_end <= start < end <= frames:
                raise ValueError(f"句子时间越界或重叠：{line['id']}")
            adjusted = _seek_start(path, start, last_end)
            if adjusted < last_end:
                boundary = (offset + adjusted) / RATE
                if boundary > cues[-1]["startSec"]:
                    cues[-1]["endSec"] = boundary
                    start = adjusted
            else:
                start = adjusted
            last_end = end
            section = line["subsectionId"]
            cue = {
                "id": line["id"],
                "text": _display_text(line["originalText"]),
                "subsectionId": section,
                "startSec": (offset + start) / RATE,
                "endSec": (offset + end) / RATE,
            }
            cues.append(cue)
            if section is not None and (not previous or previous["subsectionId"] != section):
                if section not in sections:
                    raise ValueError("句子引用了未知小节")
                markers.append({"id": section, "title": sections[section], "startSec": cue["startSec"]})
            previous = line
        offset += frames

    if not cues or len(cues) != len(source) or [s["id"] for s in markers] != list(sections):
        raise ValueError("章节不完整或小节顺序与正文不符")
    return {
        "id": chapter["id"],
        "title": chapter["title"],
        "durationSec": offset / RATE,
        "subsections": markers,
        "cues": cues,
    }, plan


def _metadata(timeline, path):
    # QuickTime puts the first marker at zero even when speech starts later.
    # Give leading silence or introductory text its own title in the M4A only.
    markers = [(round(s["startSec"] * 1000), s["title"]) for s in timeline["subsections"]]
    if markers and markers[0][0] > 0:
        markers.insert(0, (0, timeline["title"]))
    lines = [";FFMETADATA1"]
    ends = [t for t, _ in markers[1:]] + [round(timeline["durationSec"] * 1000)]
    for (start, name), end in zip(markers, ends):
        escaped = re.sub(r"([\\;#=])", r"\\\1", " ".join(name.splitlines()))
        lines.extend(
            ["[CHAPTER]", "TIMEBASE=1/1000", f"START={start}", f"END={end}", f"title={escaped}"]
        )
    path.write_text("\n".join(lines) + "\n", encoding="utf-8")
    return markers


def _encode(command, plan):
    # Stream PCM to avoid keeping a multi-hour chapter in RAM or re-encoding
    # individual AAC fragments (which would accumulate encoder padding).
    with (
        tempfile.TemporaryFile() as errors,
        subprocess.Popen(command, stdin=subprocess.PIPE, stderr=errors) as process,
    ):
        try:
            with process.stdin as sink:
                for path, pause, count in plan:
                    sink.write(bytes(pause * 2))
                    with wave.open(str(path), "rb") as wav:
                        while count:
                            chunk = wav.readframes(min(count, RATE * 4))
                            if not chunk or len(chunk) % 2:
                                raise ValueError(f"WAV 数据残缺：{path.name}")
                            sink.write(chunk)
                            count -= len(chunk) // 2
        except BrokenPipeError:
            pass
        if process.wait():
            errors.seek(0)
            raise RuntimeError("FFmpeg 编码失败：" + errors.read(1500).decode(errors="replace"))


def _verify(path, timeline, tags, markers, cover):
    raw = subprocess.check_output(
        [
            "ffprobe",
            "-v",
            "error",
            "-of",
            "json",
            "-show_format",
            "-show_streams",
            "-show_chapters",
            str(path),
        ]
    )
    info = json.loads(raw)
    audio = [s for s in info["streams"] if s["codec_type"] == "audio"]
    if (
        len(audio) != 1
        or audio[0]["codec_name"] != "aac"
        or audio[0]["channels"] != 1
        or int(audio[0]["sample_rate"]) != RATE
        or abs(float(audio[0]["duration"]) - timeline["durationSec"]) > 0.001
    ):
        raise ValueError("成品音轨规格或时长与时间轴不符")
    if cover and not any(s["disposition"]["attached_pic"] for s in info["streams"]):
        raise ValueError("成品缺少封面")
    if any(v and info["format"]["tags"].get(k) != v for k, v in tags.items()):
        raise ValueError("成品书名、作者或章节名不符")
    actual = [(round(float(c["start_time"]) * 1000), c["tags"]["title"]) for c in info["chapters"]]
    if actual != markers:
        raise ValueError("成品小节时间或名称不符")


def render_chapter(
    chapter: dict,
    parts: list[tuple[Path, list[dict]]],
    destination: Path,
    cover: Path | None,
    title: str,
    author: str,
) -> dict:
    """Write a verified M4A to local staging, returning its chapter-relative timeline."""
    timeline, plan = _layout(chapter, parts)
    tags = {"album": title, "artist": author, "title": chapter["title"]}
    destination.parent.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory(dir=destination.parent) as tmp:
        path = Path(tmp) / "chapter.m4a"
        meta = Path(tmp) / "sections.txt"
        markers = _metadata(timeline, meta)
        command = [
            "ffmpeg",
            "-nostdin",
            "-v",
            "error",
            "-xerror",
            "-f",
            "s16le",
            "-ar",
            str(RATE),
            "-ac",
            "1",
            "-i",
            "pipe:0",
            "-f",
            "ffmetadata",
            "-i",
            str(meta),
        ]
        if cover:
            command.extend(
                [
                    "-f",
                    "image2",
                    "-pattern_type",
                    "none",
                    "-i",
                    str(cover),
                    "-map",
                    "2:v:0",
                    "-c:v",
                    "copy",
                    "-disposition:v:0",
                    "attached_pic",
                ]
            )
        command.extend(
            [
                "-map",
                "0:a:0",
                "-map_chapters",
                "1",
                "-c:a",
                "aac",
                "-b:a",
                "96k",
                "-movie_timescale",
                str(RATE),
                "-movflags",
                "+faststart",
            ]
        )
        for name, value in tags.items():
            if value:
                command.extend(["-metadata", f"{name}={value}"])
        _encode(command + [str(path)], plan)
        _verify(path, timeline, tags, markers, cover)
        path.replace(destination)
    return timeline
