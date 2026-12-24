"""Durable Gemini Batch queue. Keep request identities, downloaded WAVs and alignment independent."""

import hashlib
import secrets
import time

import batchapi as api
import batchplan
import batchresult
import gemini
from jobs import digest, read, save
from voice import GlobalError


def record(job, state):
    save(job / "state.json", state)


def prepare(job, state, plan):
    if state["provider"] != "gemini" or state["model"] != gemini.MODEL:
        raise ValueError("批量合成只适用于当前 Gemini 语音模型")
    groups = batchplan.build(job, plan)
    if "batch" not in state:
        saved_count = sum("boundaries" in _entry(job, key) for chapter in groups for key, _ in chapter)
        if saved_count < state.get("progress", {}).get("done", 0):
            raise GlobalError("原任务已完成的片段缺失，暂停迁移以免重复合成")
    layout = [[(key, [c["id"] for c in cues]) for key, cues in chapter] for chapter in groups]
    # Existing queues must keep their original signature and request style on retries.
    legacy = "batch" in state and "originalLanguage" not in state["batch"]
    styles = gemini.STYLE if legacy else [gemini.STYLE, gemini.ORIGINAL_LANGUAGE_STYLE]
    signature = hashlib.sha256(
        api.encode([state["planDigest"], state["voice"], styles, layout])
    ).hexdigest()
    queue = state.setdefault(
        "batch",
        {"signature": signature, "counts": list(map(len, groups)), "jobs": [], "originalLanguage": True},
    )
    if signature != queue["signature"]:
        raise ValueError("批次分段或朗读设置已变，禁止复用已有结果")
    received = {
        key for ticket in queue["jobs"] if ticket["status"] == "received" for key in ticket["keys"]
    }
    for chapter in groups:
        for key, cues in chapter:
            if key in received and not _path(job, key).is_file():
                raise GlobalError(f"{key} 已收取的片段记录缺失，请检查任务目录")
            entry = _entry(job, key)
            if "boundaries" in entry and [b["id"] for b in entry["boundaries"]] != [
                c["id"] for c in cues
            ]:
                raise GlobalError(f"{key} 已有时间轴与分段不符")
            if "sha256" in entry or "boundaries" in entry:
                wav = _path(job, key).with_suffix(".wav")
                if not wav.is_file() or digest(wav) != entry.get("sha256"):
                    raise GlobalError(f"{key} 批量音频损坏或缺失")
    return groups


def submit(job, state, keys, lookup):
    """Persist the intent before the non-idempotent call. Lost replies are reconciled on resume."""
    label = "linecue-" + secrets.token_hex(12)
    legacy = "originalLanguage" not in state["batch"]
    data = b"".join(
        api.request_line(
            k, batchplan.transcript(lookup[k], legacy=legacy), state["voice"], legacy=legacy
        )
        for k in keys
    )
    source = api.upload(label, data)
    ticket = {"label": label, "keys": keys, "source": source, "status": "creating"}
    state["batch"]["jobs"].append(ticket)
    record(job, state)
    try:
        ticket["name"] = api.create(label, source)
    except api.Rejected:
        ticket["status"] = "rejected"
        record(job, state)
        raise
    ticket["status"] = "pending"
    record(job, state)
    return ticket


MAX_PER_JOB = 24
ACTIVE = {"creating", "pending", "downloading"}
BLOCKING_CODES = {7, 8, 16, 401, 403, 429}


def _path(job, key):
    return job / "parts" / (key + ".json")


def _entry(job, key):
    path = _path(job, key)
    return read(path) if path.exists() else {"attempts": 0}


def _ingest(job, ticket):
    """Match by key, not output order. A dropped download can replay already saved rows."""
    expected = set(ticket["keys"])
    seen = set()
    unreadable = []
    for row in api.results(ticket["file"]):
        key = row.get("key")
        if not isinstance(key, str) or key not in expected or key in seen:
            raise GlobalError("Gemini 批量结果包含重复或未知的片段编号")
        seen.add(key)
        entry = _entry(job, key)
        if entry.get("received") == ticket["label"]:
            if entry.get("blocked"):
                ticket["blocked"] = True
            continue
        if "sha256" in entry:
            raise GlobalError("禁止用批量结果覆盖已有语音")
        path = _path(job, key)
        error = row.get("error") or row.get("status") or {}
        if not isinstance(error, dict):
            raise GlobalError("批量错误记录格式异常")
        if "response" in row and error.get("code") == 0:
            error = {}
        if error.get("code") in BLOCKING_CODES:
            ticket["blocked"] = True
            entry["blocked"] = True
        else:
            entry.pop("blocked", None)
        if "response" not in row and not error:
            raise GlobalError("无法识别批量响应，请检查结果结构")
        try:
            if error:
                code = error.get("code")
                raise RuntimeError(f"语音批量请求失败（代码 {code if type(code) is int else '未知'}）")
            audio, usage = batchresult.decode(row["response"])
        except RuntimeError as exc:
            if not error and not isinstance(exc, batchresult.Incomplete):
                # Do not pay to regenerate an already returned but unreadable
                # response. Re-read the same file after fixing the decoder.
                unreadable.append(key)
                continue
            entry["error"] = str(exc)
        else:
            tmp = path.with_suffix(".tmp.wav")
            tmp.write_bytes(audio)
            tmp.replace(path.with_suffix(".wav"))
            entry.update(usage=usage, sha256=hashlib.sha256(audio).hexdigest(), alignPending=True)
            entry.pop("error", None)
        entry["received"] = ticket["label"]
        if error.get("code") not in BLOCKING_CODES:
            entry["attempts"] += 1
        save(path, entry)
    if unreadable:
        raise GlobalError(
            f"{unreadable[0]} 等 {len(unreadable)} 个返回结果未能解码。保留原批次，不重新合成"
        )
    if seen != expected:
        raise GlobalError("批量结果缺少片段。已保存收到的语音，续作时重新拉取原批次")


def collect(job, state, ticket):
    if ticket["status"] == "creating":
        ticket["name"] = api.find(ticket["label"], ticket["source"])
        ticket["status"] = "pending"
        record(job, state)
    if ticket["status"] == "pending":
        op = api.poll(ticket["name"])
        meta = op.get("metadata", {})
        if (
            op.get("name") != ticket["name"]
            or meta.get("displayName", ticket["label"]) != ticket["label"]
        ):
            raise GlobalError("云端批次与本地任务不匹配")
        status = meta.get("state", "").removeprefix("BATCH_STATE_").removeprefix("JOB_STATE_")
        ticket["remote"] = status
        ticket["stats"] = {k: int(v) for k, v in meta.get("batchStats", {}).items() if str(v).isdigit()}
        if op.get("error") or status in {"FAILED", "EXPIRED", "CANCELLED", "CANCELED"}:
            code = op.get("error", {}).get("code")
            if code not in BLOCKING_CODES:
                for key in ticket["keys"]:
                    entry = _entry(job, key)
                    if entry.get("received") != ticket["label"]:
                        entry.update(
                            attempts=entry["attempts"] + 1,
                            received=ticket["label"],
                            error="批量任务未完成",
                        )
                        save(_path(job, key), entry)
            ticket["status"] = "stopped"
            record(job, state)
            raise GlobalError("云端批次已失败、过期或取消，保留进度，请核查后再续作")
        if status not in {"SUCCEEDED", "PARTIALLY_SUCCEEDED"} and not op.get("done"):
            record(job, state)
            return
        ticket["file"] = api.checked(op.get("response", {}).get("responsesFile"), "files")
        ticket["status"] = "downloading"
        record(job, state)
    if ticket["status"] == "downloading":
        _ingest(job, ticket)
        ticket["status"] = "received"
        record(job, state)
        if ticket.get("blocked"):
            raise GlobalError("批量片段遇到权限或配额限制，保留成功结果，核查后再续作")
        if not state["batch"].get("validated") and all(
            "error" in _entry(job, k) for k in ticket["keys"]
        ):
            raise GlobalError("首次批量语音均未通过校验，暂停以排查接口或音频格式")
        state["batch"]["validated"] = True


def _progress(job, state, lookup, limit):
    progress = {"total": len(lookup), "done": 0, "failed": [], "synthesized": 0}
    for key in lookup:
        entry = _entry(job, key)
        if "sha256" in entry:
            progress["synthesized"] += 1
        if "boundaries" in entry:
            progress["done"] += 1
        elif entry["attempts"] >= limit and not entry.get("alignPending"):
            progress["failed"].append(key)
    state["progress"] = progress
    return progress


def advance(job, state, groups, align, limit, *, pilot=False, reset=False):
    """Poll existing work, align local results and enqueue only unprocessed fragments."""
    queue = state["batch"]
    tickets = queue["jobs"]
    lookup = dict(item for chapter in groups for item in chapter)
    if len(lookup) != sum(map(len, groups)):
        raise ValueError("批量片段编号冲突")
    if reset:
        for key in lookup:
            entry = _entry(job, key)
            if (
                entry["attempts"] >= limit
                and not entry.get("alignPending")
                and "boundaries" not in entry
            ):
                entry["attempts"] = 0
                if "-b" not in key:
                    entry["preserveFragment"] = True
                save(_path(job, key), entry)
    paused = []
    for ticket in tickets:
        if any(k not in lookup for k in ticket["keys"]):
            raise ValueError("批次与当前分段不符")
        if ticket["status"] in ACTIVE:
            # collect is read-only on the provider. A restarted download skips
            # received rows. Never put submit() under this retry policy.
            while True:
                try:
                    collect(job, state, ticket)
                    ticket.pop("readFailures", None)
                    break
                except api.Interrupted:
                    failures = ticket.get("readFailures", 0) + 1
                    ticket["readFailures"] = failures
                    record(job, state)
                    if failures >= limit:
                        paused.append("批次下载或查询中断，已保留可用结果")
                        break
                    time.sleep(2**failures)
                except GlobalError as exc:
                    # One unavailable result file must not orphan other paid jobs.
                    paused.append(str(exc))
                    break
    active = {key for t in tickets if t["status"] in ACTIVE for key in t["keys"]}
    progress = _progress(job, state, lookup, limit)
    record(job, state)
    if paused:
        raise GlobalError(paused[0])
    pending = []
    for chapter in groups:
        todo = []
        for key, cues in chapter:
            if key in active or key in progress["failed"]:
                continue
            entry = _entry(job, key)
            if "boundaries" in entry:
                continue
            if "sha256" not in entry:
                todo.append(key)
                continue
            if align(job, key, cues, state["voice"], False, None) is None:
                progress["failed"].append(key)
            else:
                progress["done"] += 1
            record(job, state)
        if todo:
            pending.append(todo)
    if pilot:
        if "pilot" not in queue and pending:
            queue["pilot"] = pending[0][:2]
        pilot_keys = set(queue.get("pilot", []))
        pending = [[k for k in keys if k in pilot_keys] for keys in pending]
    for keys in pending:
        for i in range(0, len(keys), MAX_PER_JOB):
            chunk = keys[i : i + MAX_PER_JOB]
            submit(job, state, chunk, lookup)
            active.update(chunk)
    if active:
        return "waiting"
    if progress["failed"]:
        raise ValueError("片段达到重试上限，请用 status 查看失败片段")
    if progress["done"] != len(lookup):
        if pilot:
            return "paused"
        raise GlobalError("仍有未完成的片段，不能生成书籍清单")
    return "ready"
