"""Gemini Files + Batch REST. A batch creation POST must never be blindly replayed."""

import http.client
import json
import os
import re
from contextlib import contextmanager
from urllib.parse import urlencode, urlsplit

import gemini
from linecue_config import api_key
from voice import GlobalError

HOST = "generativelanguage.googleapis.com"
MAX_LINE = 24 * 1024**2


def checked(name, kind):
    if (
        not isinstance(name, str)
        or not re.fullmatch(kind + r"/[a-zA-Z0-9_.-]+", name)
        or name.endswith("/..")
    ):
        raise GlobalError("Gemini 批量资源标识无效")
    return name


def encode(obj):
    return json.dumps(obj, ensure_ascii=False, separators=(",", ":")).encode()


def request_line(key, text, voice, *, legacy=False):
    if voice not in gemini.VOICES or not text.strip():
        raise ValueError("请检查批量音色和朗读稿")
    style = gemini.STYLE if legacy else gemini.style_for(text)
    part = {"text": text, "speechMetadata": {"style": style}}
    return (
        encode(
            {
                "key": key,
                "request": {
                    "contents": [{"role": "user", "parts": [part]}],
                    "generationConfig": {
                        "responseModalities": ["AUDIO"],
                        "speechConfig": {"voiceConfig": {"voice": voice}},
                    },
                },
            }
        )
        + b"\n"
    )


class Rejected(GlobalError):
    """The API explicitly refused the request, so there is no job to recover."""


class Interrupted(GlobalError):
    """Only read-only calls may be repeated after transport interruption."""


@contextmanager
def _request(method, path, body=None, headers=None, *, auth=True):
    key = api_key("gemini")
    if not key or os.environ.get("GEMINI_TTS_MODEL", gemini.MODEL) != gemini.MODEL:
        raise GlobalError("请检查 Gemini 密钥与模型")
    fields = {"Content-Type": "application/json", **(headers or {})}
    if auth:
        fields["x-goog-api-key"] = key
    conn = http.client.HTTPSConnection(HOST, timeout=180)
    try:
        conn.request(method, path, body, fields)
        r = conn.getresponse()
        if r.status == 429:
            raise Rejected(str(gemini._quota_error(r)))
        if 400 <= r.status < 500 and r.status != 408:
            raise Rejected(f"Gemini Batch 请求被拒（HTTP {r.status}），请检查项目、文件与模型权限")
        if not 200 <= r.status < 300:
            raise Interrupted(f"Gemini Batch 服务异常（HTTP {r.status}）")
        yield r
    except (http.client.HTTPException, ConnectionError, TimeoutError, OSError):
        raise Interrupted("Gemini Batch 传输中断，请检查网络和本地存储后续作") from None
    finally:
        conn.close()


def _json(method, path, data=None, headers=None, *, auth=True):
    with _request(method, path, data, headers, auth=auth) as r:
        try:
            raw = r.read(8 * 1024**2 + 1)
            obj = json.loads(raw)
            if isinstance(obj, dict):
                return obj
        except ValueError:
            pass
    raise GlobalError("Gemini Batch 返回格式异常")


def upload(label, data):
    mime = "application/jsonl"
    start = {
        "X-Goog-Upload-Protocol": "resumable",
        "X-Goog-Upload-Command": "start",
        "X-Goog-Upload-Header-Content-Length": str(len(data)),
        "X-Goog-Upload-Header-Content-Type": mime,
    }
    with _request(
        "POST", "/upload/v1beta/files", encode({"file": {"displayName": label + ".jsonl"}}), start
    ) as r:
        url = urlsplit(r.getheader("X-Goog-Upload-URL", ""))
    if url.scheme != "https" or url.netloc != HOST or not url.path.startswith("/upload/"):
        raise GlobalError("Gemini 上传地址无效")
    finish = {
        "Content-Type": mime,
        "X-Goog-Upload-Offset": "0",
        "X-Goog-Upload-Command": "upload, finalize",
    }
    obj = _json("POST", url.path + "?" + url.query, data, finish, auth=False)
    return checked(obj.get("file", {}).get("name"), "files")


def create(label, source):
    body = {"batch": {"displayName": label, "inputConfig": {"fileName": checked(source, "files")}}}
    result = _json("POST", f"/v1beta/models/{gemini.MODEL}:batchGenerateContent", encode(body))
    return checked(result.get("name"), "batches")


def find(label, source):
    """Resolve a lost create response by exact label, never by order or book title."""
    params = {"pageSize": 50}
    found = []
    while True:
        page = _json("GET", "/v1beta/batches?" + urlencode(params))
        for op in page.get("operations", page.get("batches", [])):
            info = op.get("metadata", op)
            if (
                info.get("displayName") == label
                and info.get("inputConfig", {}).get("fileName", source) == source
            ):
                found.append(checked(op.get("name"), "batches"))
        if not page.get("nextPageToken"):
            break
        params["pageToken"] = page["nextPageToken"]
    if len(found) != 1:
        raise GlobalError("未能唯一匹配上次提交的批次，为避免重复计费已暂停")
    return found[0]


def poll(name):
    return _json("GET", "/v1beta/" + checked(name, "batches"))


def results(name):
    path = "/download/v1beta/" + checked(name, "files") + ":download?alt=media"
    with _request("GET", path) as r:
        while True:
            raw = r.readline(MAX_LINE + 1)
            if not raw:
                if r.length:
                    raise Interrupted("Gemini 批量结果下载不完整")
                return
            if len(raw) > MAX_LINE:
                raise GlobalError("Gemini 批量结果单行过大")
            if raw.strip():
                try:
                    row = json.loads(raw)
                except ValueError:
                    raise Interrupted("Gemini 批量结果下载不完整或格式错误") from None
                if not isinstance(row, dict):
                    raise GlobalError("Gemini 批量结果缺少记录")
                yield row
