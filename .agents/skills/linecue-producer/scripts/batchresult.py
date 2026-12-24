"""Validate one Gemini generateContent response before caching any audio."""

import base64
import io
import struct
import wave

from voice import RATE

_PCM_LIMIT = RATE * 2 * 300  # The local aligner accepts at most five minutes.
_BASE64_LIMIT = 4 * ((_PCM_LIMIT + 65536 + 2) // 3)
_COUNTERS = {
    "promptTokenCount": "total_input_tokens",
    "candidatesTokenCount": "total_output_tokens",
    "cachedContentTokenCount": "total_cached_tokens",
    "thoughtsTokenCount": "total_thought_tokens",
    "toolUsePromptTokenCount": "total_tool_use_tokens",
    "totalTokenCount": "total_tokens",
}


class Incomplete(RuntimeError):
    """The model returned an unfinished generation, rather than a local parsing failure."""


def _get(obj, name):
    # Batch JSONL may use protobuf field names or their REST equivalents.
    if name in obj:
        return obj[name]
    return obj.get("".join("_" + c.lower() if c.isupper() else c for c in name))


def _read_wav(data):
    if int.from_bytes(data[4:8], "little") + 8 != len(data):
        raise RuntimeError("语音 WAV 文件长度异常")
    try:
        with wave.open(io.BytesIO(data), "rb") as wav:
            frames = wav.getnframes()
            if wav.getparams()[:3] != (1, 2, RATE) or not 0 < frames <= RATE * 300:
                raise ValueError
            # wave rounds down odd data sizes when computing nframes.
            pcm = wav.readframes(frames + 1)
            if len(pcm) != frames * 2:
                raise ValueError
            return pcm
    except (wave.Error, struct.error, ValueError, EOFError, RuntimeError, OSError):
        raise RuntimeError("语音 WAV 格式、时长或采样数据异常") from None


def _audio(blob):
    mime, *params = _get(blob, "mimeType").lower().split(";")
    mime = mime.strip()
    for param in params:
        key, _, value = param.partition("=")
        if key.strip() in {"rate", "channels"}:
            expected = str(RATE) if key.strip() == "rate" else "1"
            if value.strip().strip('"') != expected:
                raise RuntimeError("语音采样率或声道数不匹配")
    encoded = blob["data"]
    if not isinstance(encoded, str) or not 0 < len(encoded) <= _BASE64_LIMIT:
        raise RuntimeError("语音数据为空或过大")
    data = base64.b64decode(encoded, validate=True)
    if mime in {"audio/wav", "audio/x-wav", "audio/wave"}:
        pcm = _read_wav(data)
    elif mime in {"audio/l16", "audio/pcm"} and not data.startswith(b"RIFF"):
        # Gemini's L16 is signed little-endian PCM, 24 kHz, mono.
        pcm = data
    else:
        raise RuntimeError("语音编码不支持或与容器不符")
    if len(pcm) > _PCM_LIMIT or len(pcm) % 2 or not any(pcm):
        raise RuntimeError("语音时长异常、缺帧或静音")
    if mime in {"audio/l16", "audio/pcm"}:
        stream = io.BytesIO()
        with wave.open(stream, "wb") as wav:
            wav.setparams((1, 2, RATE, 0, "NONE", "not compressed"))
            wav.writeframes(pcm)
        return stream.getvalue()
    return data


def decode(response: dict) -> tuple[bytes, dict]:
    """Return validated WAV bytes and usage counters matching the Interactions adapter."""
    try:
        (candidate,) = response["candidates"]
        reason = _get(candidate, "finishReason")
        if reason and reason != "STOP":
            raise Incomplete("语音生成被截断或未正常完成")
        if not reason:
            raise RuntimeError("语音批量结果缺少结束原因")
        (part,) = candidate["content"]["parts"]
        data = _audio(_get(part, "inlineData"))
        metadata = _get(response, "usageMetadata")
        usage = {}
        if isinstance(metadata, dict):
            for field, key in _COUNTERS.items():
                value = _get(metadata, field)
                if type(value) is int and value >= 0:
                    usage[key] = value
        return data, usage
    except (KeyError, TypeError, AttributeError, ValueError):
        # Invalid payloads and parser errors can include private material.
        raise RuntimeError("语音批量响应格式错误或音频损坏") from None
