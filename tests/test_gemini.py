"""Gemini Interactions audio and failure handling. No API access."""

import base64
import io
import json
import os
import sys
import tempfile
import unittest
import wave
from pathlib import Path
from unittest.mock import Mock, patch

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / ".agents/skills/linecue-producer/scripts"))
import gemini


def reply_with_wav(rate=24000, pcm=b"\x01\x00" * 2400):
    stream = io.BytesIO()
    with wave.open(stream, "wb") as wav:
        wav.setparams((1, 2, rate, 0, "NONE", "not compressed"))
        wav.writeframes(pcm)
    item = {"type": "audio", "data": base64.b64encode(stream.getvalue()).decode()}
    return {
        "status": "completed",
        "steps": [{"type": "model_output", "content": [item]}],
        "usage": {"total_tokens": 120, "output_tokens_by_modality": []},
    }


class GeminiTests(unittest.TestCase):
    def setUp(self):
        self.enterContext(
            patch.dict(os.environ, {"GEMINI_API_KEY": "dummy", "GEMINI_TTS_MODEL": gemini.MODEL})
        )
        folder = self.enterContext(tempfile.TemporaryDirectory())
        self.out = Path(folder) / "audio.wav"
        self.conn = self.enterContext(patch("gemini.http.client.HTTPSConnection")).return_value
        self.response = Mock(status=200)
        self.response.read.return_value = json.dumps(reply_with_wav()).encode()
        self.conn.getresponse.return_value = self.response

    def test_adaptor(self):
        text = "大声念这句话。"
        self.assertEqual(gemini.synthesize(text, "Charon", self.out), {"total_tokens": 120})
        method, path, data, headers = self.conn.request.call_args.args
        self.assertEqual((method, path), ("POST", "/v1beta/interactions"))
        self.assertNotIn("dummy", str(data))
        self.assertEqual(headers["x-goog-api-key"], "dummy")
        payload = json.loads(data)
        self.assertFalse(payload["store"])
        self.assertEqual(payload["generation_config"]["speech_config"], [{"voice": "Charon"}])
        self.assertEqual(payload["input"][0]["content"][0]["text"], text)
        self.assertNotIn(text, payload["input"][0]["content"][0]["annotations"][0]["style"])
        with wave.open(str(self.out)) as wav:
            self.assertEqual(wav.getnframes(), 2400)
        self.conn.close.assert_called_once()

    def test_invalid_audio_is_never_saved(self):
        for reply in (
            reply_with_wav(16000),
            reply_with_wav(pcm=b"\0" * 2400),
            {"steps": []},
            {"status": "in_progress"},
            {"steps": [{"type": "model_output", "content": [{"type": "audio", "data": "!!"}]}]},
        ):
            self.response.read.return_value = json.dumps(reply).encode()
            with self.assertRaises(RuntimeError):
                gemini.synthesize("一", "Charon", self.out)
            self.assertFalse(self.out.exists())

    def test_auth_and_quota_pause(self):
        for code in (400, 401, 403, 404, 429):
            self.response.status = code
            self.response.getheader.return_value = "25"
            with self.assertRaises(gemini.GlobalError) as cause:
                gemini.synthesize("一", "Iapetus", self.out)
            self.assertNotIn("dummy", str(cause.exception))
        self.response.read.assert_called_once_with(32 * 1024)
        self.assertFalse(self.out.exists())

    def test_quota_diagnostics(self):
        self.response.status = 429
        self.response.getheader.return_value = ""
        self.response.read.return_value = b'{"error":{"message":"sensitive","quotaId":"RequestsPerDayPerModel-FreeTier","quotaValue":"10","retryDelay":"61s"}}'
        with self.assertRaises(gemini.GlobalError) as cause:
            gemini.synthesize("正文", "Algenib", self.out)
        self.assertIn("免费层每日配额", str(cause.exception))
        self.assertIn("上限 10", str(cause.exception))
        self.assertNotIn("sensitive", str(cause.exception))

    def test_interrupted_response_is_retryable(self):
        self.response.status = 503
        with self.assertRaises(RuntimeError) as cause:
            gemini.synthesize("一", "Algenib", self.out)
        self.assertNotIsInstance(cause.exception, gemini.GlobalError)
        self.conn.close.assert_called_once()
        self.assertFalse(self.out.exists())

    def test_pace_counts_from_previous_request_start(self):
        with (
            patch.dict(os.environ, {"LINECUE_GEMINI_INTERVAL": "21"}),
            patch.object(gemini, "_previous_start", 100),
            patch.object(gemini.time, "monotonic", side_effect=[113, 121, 148, 148]),
            patch.object(gemini.time, "sleep") as wait,
        ):
            gemini._pace()
            gemini._pace()
            wait.assert_called_once_with(8)
