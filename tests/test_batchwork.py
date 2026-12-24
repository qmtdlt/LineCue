"""Offline Batch smoke tests using a synthetic book, WAV and fake Google responses."""

import base64
import hashlib
import json
import shutil
import sys
import unittest
from pathlib import Path
from unittest.mock import patch

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / ".agents/skills/linecue-producer/scripts"))
import batchapi
import batchplan
import jobs
import review_audio
import test_production
import voice


def row(key="01-b00001"):
    audio = {
        "mimeType": "audio/L16;rate=24000",
        "data": base64.b64encode(b"\xff\x00\x01\xff" * 12000).decode(),
    }
    return {
        "key": key,
        "response": {
            "candidates": [{"content": {"parts": [{"inlineData": audio}]}, "finishReason": "STOP"}],
            "usageMetadata": {"totalTokenCount": 101},
        },
    }


@unittest.skipUnless(shutil.which("ffmpeg") and shutil.which("ffprobe"), "需 FFmpeg")
class BatchPipeline(unittest.TestCase):
    cli = test_production.PipelineTest.cli
    speak = staticmethod(test_production.PipelineTest.speak)
    times = staticmethod(test_production.PipelineTest.times)

    def setUp(self):
        test_production.PipelineTest.setUp(self)
        self.upload = self.enterContext(patch.object(batchapi, "upload", return_value="files/input"))
        self.create = self.enterContext(patch.object(batchapi, "create", return_value="batches/run"))
        self.poll = self.enterContext(
            patch.object(
                batchapi,
                "poll",
                return_value={"name": "batches/run", "metadata": {"state": "BATCH_STATE_RUNNING"}},
            )
        )
        self.find = self.enterContext(patch.object(batchapi, "find", return_value="batches/run"))
        self.results = self.enterContext(
            patch.object(batchapi, "results", return_value=[row("01-b00002"), row()])
        )
        self.gemini_synth.side_effect = AssertionError("禁止调用普通 API")

    def start(self):
        return self.cli("run", "--provider", "gemini", "--voice", "Algenib", "--batch", "--once")

    def finished(self):
        self.poll.return_value = {
            "name": "batches/run",
            "done": True,
            "metadata": {"state": "BATCH_STATE_SUCCEEDED"},
            "response": {"responsesFile": "files/output"},
        }

    def test_restart_pending_and_consume_out_of_order(self):
        self.assertEqual(self.start()["phase"], "waiting")
        self.assertFalse((self.job / "release/book.json").exists())
        self.assertEqual(self.cli("run", "--once")["phase"], "waiting")
        self.create.assert_called_once()
        self.finished()
        info = self.cli("run", "--once")
        self.assertEqual(info["phase"], "ready")
        self.assertEqual(info["usage"]["total_tokens"], 202)
        self.assertEqual(info["progress"]["done"], 2)
        timeline = jobs.read(self.job / "release/text/01.json")
        self.assertEqual(
            [c["text"] for c in timeline["cues"]], ["这是2018年。", "天晴了。", "过了一天。"]
        )
        self.cli("run")
        self.create.assert_called_once()
        self.results.assert_called_once()

    def test_legacy_batch_keeps_its_signature_and_pending_request(self):
        self.start()
        state = jobs.state_of(self.job)
        plan = jobs.read(self.job / "plan.json")
        groups = batchplan.build(self.job, plan)
        layout = [[(key, [c["id"] for c in cues]) for key, cues in ch] for ch in groups]
        del state["batch"]["originalLanguage"]
        state["batch"]["signature"] = hashlib.sha256(
            batchapi.encode([state["planDigest"], state["voice"], batchapi.gemini.STYLE, layout])
        ).hexdigest()
        jobs.save(self.job / "state.json", state)
        self.finished()
        self.assertEqual(self.cli("run", "--once")["phase"], "ready")
        self.create.assert_called_once()
        self.upload.assert_called_once()

    def test_lost_post_response_matched_on_resume(self):
        self.create.side_effect = voice.GlobalError("断网")
        with self.assertRaises(voice.GlobalError):
            self.start()
        self.assertEqual(self.cli("status")["batches"][0]["status"], "creating")
        self.cli("run", "--once")
        self.find.assert_called_once()
        self.create.assert_called_once()

    def test_migrate_without_resynthesizing(self):
        def first_then_pause(*args):
            if self.gemini_synth.call_count == 1:
                return self.speak(*args)
            raise voice.GlobalError("配额")

        self.gemini_synth.side_effect = first_then_pause
        with self.assertRaises(voice.GlobalError):
            self.cli("run", "--provider", "gemini", "--voice", "Algenib")
        old = self.job / "parts/01-00001.json"
        original = old.read_bytes()
        self.start()
        self.assertEqual(len(self.upload.call_args.args[1].splitlines()), 1)
        self.assertEqual(json.loads(self.upload.call_args.args[1])["key"], "01-b00001")
        self.finished()
        self.results.return_value = [row()]
        self.assertEqual(self.cli("run", "--once")["phase"], "ready")
        self.assertEqual(old.read_bytes(), original)
        self.assertEqual(self.gemini_synth.call_count, 2)
        usage = review_audio.review(self.job)["usage"]
        self.assertEqual(usage["gemini:standard"]["total_tokens"], 10)
        self.assertEqual(usage["gemini:batch"]["total_tokens"], 101)
        self.assertEqual(usage["gemini:batch"]["partialUsage"], 1)

    def test_incomplete_download_replays_received_rows_only_once(self):
        self.start()
        self.finished()
        self.results.return_value = [row()]
        with self.assertRaisesRegex(voice.GlobalError, "缺少片段"):
            self.cli("run", "--once")
        self.results.return_value = [row(), row("01-b00002")]
        self.assertEqual(self.cli("run", "--once")["phase"], "ready")
        self.assertEqual(jobs.read(self.job / "parts/01-b00001.json")["attempts"], 1)
        self.create.assert_called_once()

    def test_alignment_failure_does_not_buy_more_audio(self):
        self.start()
        self.finished()
        self.align.side_effect = RuntimeError("对齐失败")
        with self.assertRaisesRegex(ValueError, "上限"):
            self.cli("run", "--once")
        self.assertEqual(self.align.call_count, 8)
        with self.assertRaisesRegex(ValueError, "上限"):
            self.cli("run", "--once")
        self.assertEqual(self.align.call_count, 8)
        self.align.side_effect = self.times
        self.assertEqual(self.cli("run", "--once", "--retry-failed")["phase"], "ready")
        self.create.assert_called_once()

    def test_global_fault_does_not_consume_retry(self):
        self.start()
        self.finished()
        self.results.return_value = [
            row(),
            {"key": "01-b00002", "error": {"code": 8, "message": "private"}},
        ]
        with self.assertRaisesRegex(voice.GlobalError, "配额"):
            self.cli("run", "--once")
        saved = jobs.read(self.job / "parts/01-b00002.json")
        self.assertEqual(saved["attempts"], 0)
        self.assertNotIn("private", str(saved))
        self.assertEqual(self.cli("run", "--once")["phase"], "waiting")
        self.assertEqual(json.loads(self.upload.call_args.args[1])["key"], "01-b00002")
        self.results.return_value = [row("01-b00002")]
        self.assertEqual(self.cli("run", "--once")["phase"], "ready")

    def test_retry_only_failed_key_and_stop_after_four_attempts(self):
        self.start()
        self.finished()
        bad = {"key": "01-b00002", "error": {"code": 13}}
        self.results.return_value = [row(), bad]
        self.cli("run", "--once")
        self.results.return_value = [bad]
        for _ in range(2):
            self.cli("run", "--once")
        for _ in range(2):
            with self.assertRaisesRegex(ValueError, "上限"):
                self.cli("run", "--once")
        self.assertEqual(self.create.call_count, 4)
        self.assertTrue(
            all(
                json.loads(call.args[1])["key"] == "01-b00002" for call in self.upload.call_args_list[1:]
            )
        )
        self.assertEqual(self.cli("status")["progress"]["failed"], ["01-b00002"])
        self.assertFalse((self.job / "release/book.json").exists())

    def test_transport_retry_keeps_the_same_paid_job(self):
        self.start()
        self.finished()
        self.results.side_effect = [batchapi.Interrupted("断网"), [row(), row("01-b00002")]]
        self.assertEqual(self.cli("run", "--once")["phase"], "ready")
        self.create.assert_called_once()
        self.assertEqual(self.results.call_count, 2)

    def test_decode_problem_recovers_from_existing_file(self):
        self.start()
        self.finished()
        self.results.return_value = [{"key": "01-b00001", "response": {}}, row("01-b00002")]
        with self.assertRaisesRegex(voice.GlobalError, "未能解码"):
            self.cli("run", "--once")
        self.assertTrue((self.job / "parts/01-b00002.wav").exists())
        self.assertEqual(self.cli("status")["batches"][0]["status"], "downloading")
        self.results.return_value = [row("01-b00002"), row()]
        self.assertEqual(self.cli("run", "--once")["phase"], "ready")
        self.create.assert_called_once()

    def test_missing_completed_fragment_prevents_paid_migration(self):
        self.gemini_synth.side_effect = self.speak
        self.cli("run", "--provider", "gemini", "--voice", "Algenib")
        state = jobs.state_of(self.job)
        state["phase"] = "paused"
        jobs.save(self.job / "state.json", state)
        for ext in ("wav", "json"):
            (self.job / f"parts/01-00001.{ext}").unlink()
        with self.assertRaisesRegex(voice.GlobalError, "原任务"):
            self.start()
        self.upload.assert_not_called()

    def test_missing_first_result_does_not_prevent_second_download(self):
        with patch("batchwork.MAX_PER_JOB", 1):
            self.start()
        self.finished()
        self.results.side_effect = [batchapi.Rejected("结果不可用"), [row("01-b00002")]]
        with self.assertRaisesRegex(voice.GlobalError, "不可用"):
            self.cli("run", "--once")
        self.assertEqual(self.results.call_count, 2)
        self.assertEqual(self.create.call_count, 2)
        self.assertTrue((self.job / "parts/01-b00002.wav").exists())

    def test_pilot_limits_first_submit_and_is_not_replayed(self):
        plan = jobs.read(self.job / "plan.json")
        ch = plan["chapters"][0]
        ch["subsections"].append({"id": "extra", "title": "第三节"})
        ch["cues"].append({**ch["cues"][-1], "id": "extra-cue", "subsectionId": "extra"})
        jobs.save(self.job / "plan.json", plan)
        self.cli("run", "--provider", "gemini", "--voice", "Algenib", "--batch", "--pilot", "--once")
        self.assertEqual(len(self.upload.call_args.args[1].splitlines()), 2)
        self.finished()
        self.assertEqual(self.cli("run", "--pilot", "--once")["phase"], "paused")
        self.assertEqual(self.cli("run", "--once")["phase"], "waiting")
        self.assertEqual(json.loads(self.upload.call_args.args[1])["key"], "01-b00003")
        self.results.return_value = [row("01-b00003")]
        self.assertEqual(self.cli("run", "--once")["phase"], "ready")
        self.assertEqual(self.create.call_count, 2)
