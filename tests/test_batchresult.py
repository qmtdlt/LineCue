"""Synthetic Batch API responses. No network or user assets required."""

import base64
import io
import sys
import unittest
import wave
from pathlib import Path
from unittest.mock import patch

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / ".agents/skills/linecue-producer/scripts"))
import batchresult

PCM = b"\x00\x40\x00\xc0" * 1200


def wav(pcm=PCM, rate=24000, channels=1, width=2):
    buf = io.BytesIO()
    with wave.open(buf, "wb") as stream:
        stream.setparams((channels, width, rate, 0, "NONE", "not compressed"))
        stream.writeframes(pcm)
    return buf.getvalue()


def reply(data, mime="audio/wav", reason="STOP"):
    blob = {"data": base64.b64encode(data).decode("ascii"), "mimeType": mime}
    candidate = {"finishReason": reason, "content": {"parts": [{"inlineData": blob}]}}
    return {"candidates": [candidate]}


class BatchResultTests(unittest.TestCase):
    def test_wav_preserved_and_usage_normalized(self):
        response = reply(wav())
        response["usageMetadata"] = {
            "promptTokenCount": 55,
            "candidatesTokenCount": 98,
            "totalTokenCount": 153,
            "cachedContentTokenCount": 0,
            "thoughtsTokenCount": -1,
            "toolUsePromptTokenCount": True,
            "promptTokensDetails": [{"tokenCount": 55}],
            "other": "sensitive",
        }
        data, usage = batchresult.decode(response)
        self.assertEqual(data, wav())
        self.assertEqual(
            usage,
            {
                "total_input_tokens": 55,
                "total_output_tokens": 98,
                "total_tokens": 153,
                "total_cached_tokens": 0,
            },
        )

    def test_raw_little_endian_pcm(self):
        for mime in ["audio/L16;codec=pcm;rate=24000", "audio/pcm; channels=1"]:
            self.assertEqual(batchresult.decode(reply(PCM, mime)), (wav(), {}))

    def test_protobuf_field_names(self):
        blob = {"mime_type": "audio/wav", "data": base64.b64encode(wav()).decode()}
        response = {
            "candidates": [{"finish_reason": "STOP", "content": {"parts": [{"inline_data": blob}]}}],
            "usage_metadata": {"total_token_count": 125},
        }
        self.assertEqual(batchresult.decode(response), (wav(), {"total_tokens": 125}))

    def assert_invalid(self, response):
        with self.assertRaisesRegex(RuntimeError, "^语音") as cause:
            batchresult.decode(response)
        self.assertNotIn("sensitive", str(cause.exception))

    def test_damaged_incompatible_or_silent_audio(self):
        for data in [
            wav(rate=16000),
            wav(channels=2),
            wav(width=1),
            wav(pcm=PCM[:-1]),
            wav(pcm=bytes(240)),
            wav()[:-2],
            b"RIFF" + (4).to_bytes(4, "little") + b"WAVE",
            b"RIFF" + (12).to_bytes(4, "little") + b"WAVEJUNK" + bytes([255]) * 4,
            b"not a wave",
        ]:
            self.assert_invalid(reply(data))
        for data, mime in [
            (PCM, "audio/mpeg"),
            (PCM, "audio/L16;rate=16000"),
            (PCM, "audio/pcm;channels=2"),
            (wav(), "audio/l16"),
            (bytes(600), "audio/pcm"),
            (PCM[:-1], "audio/L16"),
            (b"", "audio/l16"),
        ]:
            self.assert_invalid(reply(data, mime))

    def test_oversize_payload_rejected_before_decode(self):
        with patch.object(batchresult, "_BASE64_LIMIT", 100), patch("base64.b64decode") as decode:
            self.assert_invalid(reply(wav()))
            decode.assert_not_called()
        with patch.object(batchresult, "_PCM_LIMIT", len(PCM) - 2):
            self.assert_invalid(reply(PCM, "audio/l16"))

    def test_malformed_blocked_or_incomplete_result(self):
        bad = reply(wav())
        bad["candidates"][0]["content"]["parts"][0]["inlineData"]["data"] = "sensitive:??"
        multiple = reply(wav())
        multiple["candidates"][0]["content"]["parts"] *= 2
        for response in [
            None,
            {},
            {"candidates": []},
            {"error": {"message": "sensitive"}},
            {"candidates": [{"finishReason": "STOP", "content": {"parts": [{"text": "sensitive"}]}}]},
            {"candidates": reply(wav())["candidates"] * 2},
            bad,
            multiple,
            reply(wav(), reason=None),
            reply(wav(), reason="MAX_TOKENS"),
            reply(wav(), reason="SAFETY"),
        ]:
            self.assert_invalid(response)
