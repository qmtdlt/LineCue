"""Produce one chapter at a time. An alignment retry can reuse the same PCM."""

import hashlib
import math
import shutil
import time
import wave
from itertools import chain

import batchplan
import batchwork
import gemini
import media
import voice
from delivery import inventory
from jobs import (
    LEGACY_MODEL,
    digest,
    fragments,
    read,
    save,
    state_of,
    status,
    validate_plan,
)
from linecue_config import api_key

MAX_ATTEMPTS = 4
PROVIDERS = {"gemini": gemini, "openai": voice}
PREVIEW_VOICES = {"gemini": ("Charon", "Iapetus", "Algenib"), "openai": ("cedar", "marin", "alloy")}


def select_provider(provider, names):
    if provider not in PROVIDERS:
        raise ValueError("请先选择语音服务，指定 --provider openai 或 --provider gemini")
    adapter = PROVIDERS[provider]
    if not set(names).issubset(adapter.VOICES):
        raise ValueError("请指定同一语音服务下有效的音色")
    return provider, adapter


def counters(job, state):
    by_provider = {}
    previews = ((e.get("provider", "openai"), e) for e in state["previews"].values())
    parts = ((state["provider"], read(p)) for p in (job / "parts").glob("*.json"))
    for provider, entry in chain(previews, parts):
        totals = by_provider.setdefault(provider, {})
        for key, value in entry.get("usage", {}).items():
            if isinstance(value, (float, int)):
                totals[key] = totals.get(key, 0) + value
    # Keep the original flat report for one service. Tokens across providers are not comparable.
    if len(by_provider) == 1:
        return next(iter(by_provider.values()))
    return by_provider


def preview(job, voices=None, provider=None):
    state = state_of(job)
    if state["phase"] != "prepared":
        raise ValueError("已开始生产，不能更换音色")
    if voices is None:
        voices = PREVIEW_VOICES.get(provider, ())
    provider, adapter = select_provider(provider, voices)
    if len(voices) != 3 or len(set(voices)) != 3:
        raise ValueError("请指定三种不同的可用音色")
    plan = read(job / "plan.json")
    validate_plan(plan)
    excerpt = []
    size = 0
    for ch in plan["chapters"]:
        for cue in ch["cues"]:
            text = cue["speechText"]
            if excerpt and size + len(text) > 290:
                break
            excerpt.append(cue)
            size += len(text)
            if size >= 230:
                break
        if excerpt:
            break
    sample = batchplan.transcript(excerpt)
    # Old OpenAI previews used just the text hash. Keep them reusable for the same model.
    identity = (
        "" if provider == "openai" and adapter.MODEL == LEGACY_MODEL else f"{provider}:{adapter.MODEL}:"
    )
    if provider == "gemini" and gemini.style_for(sample) != gemini.STYLE:
        identity += gemini.style_for(sample)
    key = hashlib.sha256((identity + sample).encode()).hexdigest()[:16]
    folder = job / "previews"
    folder.mkdir(exist_ok=True)
    choices = {}
    for name in voices:
        path = folder / f"{key}-{name}.wav"
        if path.name not in state["previews"] or not path.exists():
            tmp = folder / "preview.tmp.wav"
            usage = adapter.synthesize(sample, name, tmp)
            tmp.replace(path)
            state["previews"][path.name] = {
                "provider": provider,
                "model": adapter.MODEL,
                "voice": name,
                "usage": usage,
            }
            save(job / "state.json", state)
        choices[name] = str(path)
    state["lastPreview"] = {"provider": provider, "model": adapter.MODEL, "voices": list(voices)}
    state["usage"] = counters(job, state)
    save(job / "state.json", state)
    return {
        "job": job.name,
        "provider": provider,
        "model": adapter.MODEL,
        "previews": choices,
        "usage": state["usage"],
    }


def fragment(job, key, cues, name, reset, adapter):
    path = job / "parts" / (key + ".json")
    wav = path.with_suffix(".wav")
    entry = read(path) if path.exists() else {"attempts": 0}
    if "boundaries" in entry:
        if not wav.exists() or digest(wav) != entry["sha256"]:
            raise ValueError(f"{key} 已完成的音频丢失或变化，请先检查任务目录")
        return wav, entry["boundaries"]
    if reset and entry["attempts"] >= MAX_ATTEMPTS:
        entry["attempts"] = 0
    texts = [c["speechText"] for c in cues]
    while entry["attempts"] < MAX_ATTEMPTS or entry.get("alignPending"):
        # Batch ingestion has already counted this synthesis attempt.
        if not entry.pop("alignPending", False):
            entry["attempts"] += 1
        save(path, entry)
        try:
            if "sha256" not in entry:
                if adapter is None:
                    raise voice.GlobalError(f"{key} 缺少批量语音，禁止转为普通请求")
                tmp = wav.with_suffix(".tmp.wav")
                usage = adapter.synthesize(batchplan.transcript(cues), name, tmp)
                tmp.replace(wav)
                entry.update(usage=usage, sha256=digest(wav))
                save(path, entry)
            if not wav.exists() or digest(wav) != entry["sha256"]:
                raise voice.GlobalError(f"{key} 缓存音频异常")
            spans, words = voice.align(wav, texts)
            with wave.open(str(wav)) as f:
                seconds = f.getnframes() / f.getframerate()
            last_end = 0
            boundaries = []
            for cue, (start, end) in zip(cues, spans, strict=True):
                if not (math.isfinite(end) and last_end <= start < end <= seconds):
                    raise ValueError("时间轴越界、重叠或无效")
                boundaries.append({"id": cue["id"], "startSec": start, "endSec": end})
                last_end = end
            if not words:
                raise ValueError("对齐结果为空")
        except voice.GlobalError:
            entry["attempts"] -= 1
            save(path, entry)
            raise
        except OSError as exc:
            if exc.errno is not None and exc.errno in (13, 28, 30):
                raise voice.GlobalError("本地存储不可用，请检查权限和空间") from exc
            error = type(exc).__name__
        except (RuntimeError, ValueError, wave.Error, EOFError) as exc:
            # These messages are controlled by the local adapters. Never store upstream data.
            error = type(exc).__name__
            if type(exc) is RuntimeError and str(exc).startswith(
                ("OpenAI ", "语音", "对齐", "音频", "字词", "朗读")
            ):
                error = str(exc)[:80]
        else:
            entry.pop("error", None)
            entry.update(boundaries=boundaries, words=words)
            save(path, entry)
            return wav, boundaries
        entry["error"] = error
        save(path, entry)
        if entry["attempts"] < MAX_ATTEMPTS:
            time.sleep(2 ** entry["attempts"])
    return None


def run(job, name=None, reset=False, provider=None, *, batch=False, pilot=False, once=False):
    state = state_of(job)
    name = name or state["voice"]
    if not name or state["voice"] not in (None, name):
        raise ValueError("首次运行需指定有效音色，续作时不能混用音色")
    if provider and state.get("provider") not in (None, provider):
        raise ValueError("续作时不能更换语音服务")
    last = state.get("lastPreview", {}) if state["phase"] == "prepared" else {}
    if last and provider and last["provider"] != provider:
        raise ValueError("服务与最近一次试听不同，请先用新服务重新试听")
    provider, adapter = select_provider(
        provider or state.get("provider") or last.get("provider"), [name]
    )
    if last and last["model"] != adapter.MODEL:
        raise ValueError("试听模型已改变，请重新试听")
    if state.get("model") not in (None, adapter.MODEL):
        raise ValueError("续作时不能更换语音模型")
    if state["phase"] in {"ready", "staged", "published"}:
        return status(job)
    batch = batch or "batch" in state
    if batch and provider != "gemini":
        raise ValueError("批量生产需要 Gemini")
    if (pilot or once) and not batch:
        raise ValueError("请指定 --batch 启用批量生产")
    key_name = "GEMINI_API_KEY" if provider == "gemini" else "OPENAI_API_KEY"
    if not api_key(provider):
        raise voice.GlobalError(f"请配置 {key_name}")
    if not all(shutil.which(tool) for tool in ("ffmpeg", "ffprobe")):
        raise ValueError("需要 ffmpeg 和 ffprobe")
    plan_path = job / "plan.json"
    plan = read(plan_path)
    validate_plan(plan)
    if state["phase"] == "prepared":
        save(plan_path, plan)
        state.update(provider=provider, model=adapter.MODEL, voice=name, planDigest=digest(plan_path))
    if digest(plan_path) != state["planDigest"]:
        raise ValueError("任务开始后朗读稿发生改变，已暂停，避免错误复用音频")
    release = job / "release"
    if digest(release / "source.epub") != state["source"]:
        raise ValueError("源文件已改变")
    (job / "parts").mkdir(exist_ok=True)
    (release / "audio").mkdir(exist_ok=True)
    cover = release / "cover.jpg"
    book = {
        "schemaVersion": 1,
        "id": job.name,
        "title": plan["title"],
        "author": plan["author"],
        "sourceFile": "source.epub",
        "coverFile": "cover.jpg" if cover.exists() else None,
        "chapters": [],
    }
    if batch:
        groups = batchwork.prepare(job, state, plan)
    else:
        groups = [
            [(f"{index:02d}-{seq:05d}", cues) for seq, cues in enumerate(fragments(ch), 1)]
            for index, ch in enumerate(plan["chapters"], 1)
        ]
    progress = {"total": sum(map(len, groups)), "done": 0, "failed": []}
    state.update(phase="running")
    if not batch or "progress" not in state:
        state["progress"] = progress
    save(job / "state.json", state)
    try:
        # On resume, collect any expiring cloud results first. align() loads
        # the cached model lazily when there is actually audio to process.
        if not batch or not state["batch"]["jobs"]:
            voice.prepare_aligner()
        if batch:
            while True:
                state["phase"] = "running"
                phase = batchwork.advance(
                    job, state, groups, fragment, MAX_ATTEMPTS, pilot=pilot, reset=reset
                )
                reset = False
                if phase == "ready":
                    progress = state["progress"]
                    break
                state.update(phase=phase, usage=counters(job, state))
                save(job / "state.json", state)
                if phase == "paused" or once:
                    return status(job)
                time.sleep(60)
        for index, chapter in enumerate(plan["chapters"], 1):
            number = f"{index:02d}"
            parts = []
            for key, cues in groups[index - 1]:
                result = fragment(job, key, cues, name, reset, None if batch else adapter)
                if result is None:
                    progress["failed"].append(key)
                else:
                    if not batch:
                        progress["done"] += 1
                    parts.append(result)
                if not batch:
                    save(job / "state.json", state)
            if progress["failed"]:
                continue
            audio = f"audio/{number}.m4a"
            text = f"text/{number}.json"
            data = media.render_chapter(
                chapter,
                parts,
                release / audio,
                cover if cover.exists() else None,
                plan["title"],
                plan["author"],
            )
            save(release / text, data)
            record = {k: v for k, v in data.items() if k != "cues"}
            record.update(audioFile=audio, textFile=text)
            book["chapters"].append(record)
        if progress["failed"]:
            raise ValueError("片段达到重试上限，未发布。请用 status 查看失败片段")
        save(release / "book.json", book)
        files = inventory(job)
        state.update(
            phase="ready",
            files=files,
            bytes=sum(f["size"] for f in files.values()),
            durationSec=sum(c["durationSec"] for c in book["chapters"]),
        )
    finally:
        if state["phase"] == "running":
            state["phase"] = "paused"
        state["usage"] = counters(job, state)
        save(job / "state.json", state)
    return status(job)
