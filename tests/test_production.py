"""Exercise the actual pipeline offline, replacing only speech, alignment and Drive."""

import hashlib
import io
import json
import os
import shutil
import sys
import tempfile
import unittest
import wave
from pathlib import Path
from unittest.mock import patch
from zipfile import ZipFile

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / ".agents/skills/linecue-producer/scripts"))
import gemini
import jobs
import produce
import review_audio
import voice


@unittest.skipUnless(shutil.which("ffmpeg") and shutil.which("ffprobe"), "需要 FFmpeg")
class PipelineTest(unittest.TestCase):
    def setUp(self):
        self.enterContext(patch("linecue_config.settings", return_value={}))
        scratch = tempfile.TemporaryDirectory()
        self.addCleanup(scratch.cleanup)
        self.root = Path(scratch.name).resolve()
        self.shelf = self.root / "电子书"
        self.shelf.mkdir()
        self.source = self.root / "input.epub"
        with ZipFile(self.source, "w") as book:
            book.writestr(
                "META-INF/container.xml", '<container><rootfile full-path="a.opf"/></container>'
            )
            book.writestr(
                "a.opf",
                "<package><metadata><title>山风</title><creator>甲</creator></metadata>"
                '<manifest><item id="1" href="1.xhtml"/></manifest>'
                '<spine><itemref idref="1"/></spine></package>',
            )
            book.writestr(
                "1.xhtml",
                "<html><body><h1>第一章</h1><h2>出门</h2>"
                "<p>这是2018年。天晴了。</p><h2>归来</h2><p>过了一天。</p>"
                "<h1>后记</h1><p>跳过。</p></body></html>",
            )
        self.enterContext(patch.object(jobs, "HOME", self.root / "private"))
        self.enterContext(patch.dict(os.environ, {"OPENAI_API_KEY": "test", "GEMINI_API_KEY": "test"}))
        self.enterContext(patch.object(voice, "prepare_aligner"))
        self.synth = self.enterContext(patch.object(voice, "synthesize", side_effect=self.speak))
        self.gemini_synth = self.enterContext(patch.object(gemini, "synthesize", side_effect=self.speak))
        self.align = self.enterContext(patch.object(voice, "align", side_effect=self.times))
        self.enterContext(patch("time.sleep"))
        info = produce.main(["prepare", str(self.source)])
        self.job = Path(info["path"])
        self.dest = self.shelf / "山风"

    def cli(self, cmd, *args):
        return produce.main([cmd, self.job.name, *map(str, args)])

    @staticmethod
    def speak(text, name, target):
        with wave.open(str(target), "wb") as out:
            out.setparams((1, 2, 24000, 0, "NONE", "not compressed"))
            out.writeframes(b"\xff\x00\x01\xff" * 12000)
        return {"total_tokens": 10}

    @staticmethod
    def times(path, texts):
        return [(i * 0.45, i * 0.45 + 0.4) for i in range(len(texts))], [{"text": "测试"}]

    def test_service_then_voice_before_synthesis(self):
        status = self.cli("status")
        self.assertIsNone(status["provider"])
        self.assertGreater(status["languageHint"]["hanCharacters"], 0)
        for args in [
            ("preview",),
            ("preview", "--voices", "cedar", "marin", "alloy"),
            ("run", "--voice", "Charon"),
        ]:
            with self.assertRaisesRegex(ValueError, "请先选择语音服务"):
                self.cli(*args)
        self.synth.assert_not_called()
        self.gemini_synth.assert_not_called()
        self.cli("preview", "--provider", "openai")
        self.assertEqual(self.cli("status")["phase"], "prepared")
        with self.assertRaisesRegex(ValueError, "音色"):
            self.cli("run", "--provider", "openai")
        with self.assertRaisesRegex(ValueError, "试听"):
            self.cli("run", "--provider", "gemini", "--voice", "Charon")
        with self.assertRaisesRegex(ValueError, "音色"):
            self.cli("run", "--voice", "Charon")
        self.assertEqual(self.synth.call_count, 3)
        self.gemini_synth.assert_not_called()
        self.align.assert_not_called()
        self.assertEqual(self.cli("run", "--voice", "cedar")["provider"], "openai")

    def test_english_book_does_not_choose_a_provider(self):
        source = self.root / "english.epub"
        with ZipFile(self.source) as original, ZipFile(source, "w") as book:
            for name in original.namelist():
                data = original.read(name)
                if name == "a.opf":
                    data = data.replace(b"<metadata>", b"<metadata><language>en-US</language>")
                if name == "1.xhtml":
                    data = b"<html><body><h1>One</h1><p>Good morning. Time to go!</p></body></html>"
                book.writestr(name, data)
        info = produce.main(["prepare", str(source)])
        self.job = Path(info["path"])
        self.assertEqual(
            info["languageHint"],
            {
                "declared": ["en-US"],
                "hanCharacters": 0,
                "latinWords": 5,
            },
        )
        self.assertIsNone(info["provider"])
        self.synth.assert_not_called()
        self.gemini_synth.assert_not_called()
        for provider, mock in (("gemini", self.gemini_synth), ("openai", self.synth)):
            self.cli("preview", "--provider", provider)
            self.assertEqual(mock.call_count, 3)
            self.assertEqual(mock.call_args.args[0], "Good morning. Time to go!")
        self.assertEqual(self.cli("run", "--provider", "openai", "--voice", "marin")["phase"], "ready")
        self.assertEqual(self.synth.call_args.args[0], "Good morning. Time to go!")
        self.assertEqual(self.gemini_synth.call_count, 3)

    def test_missing_key_stops_before_model_loading(self):
        with patch.dict(os.environ, {"OPENAI_API_KEY": ""}), self.assertRaises(voice.GlobalError):
            self.cli("run", "--provider", "openai", "--voice", "cedar")
        self.assertFalse(self.synth.called)
        voice.prepare_aligner.assert_not_called()
        self.assertEqual(self.cli("status")["phase"], "prepared")

    def test_review_keeps_original_and_flags_numeric_names(self):
        plan = jobs.read(self.job / "plan.json")
        sample = plan["chapters"][0]["cues"][0]
        sample["originalText"] = "这是7-11。"
        sample["speechText"] = "这是七十一。"
        flagged = jobs.pronunciation_review(plan)
        self.assertEqual([item["id"] for item in flagged], [sample["id"]])
        self.assertEqual(flagged[0]["originalText"], "这是7-11。")

    def test_audio_review_rejects_prepared_job(self):
        with self.assertRaises(ValueError):
            review_audio.review(self.job)
        self.gemini_synth.assert_not_called()
        self.synth.assert_not_called()

    def test_audio_review_rejects_missing_cues_and_modified_audio(self):
        self.cli("run", "--provider", "gemini", "--voice", "Charon")
        path = self.job / "parts/01-00001.json"
        entry = jobs.read(path)
        jobs.save(path, {**entry, "boundaries": entry["boundaries"][:1]})
        with self.assertRaisesRegex(ValueError, "未覆盖全书"):
            review_audio.review(self.job)
        jobs.save(path, entry)
        path.with_suffix(".wav").write_bytes(b"damaged")
        with self.assertRaisesRegex(ValueError, "音频已改变"):
            review_audio.review(self.job)

    def test_audio_review_sorts_by_spoken_chars_per_second_without_writing(self):
        plan = jobs.read(self.job / "plan.json")
        longer = "不知不觉间，已经过去了一整天。"
        plan["chapters"][0]["cues"][2]["speechText"] = longer
        jobs.save(self.job / "plan.json", plan)

        def speak(text, name, target):
            if text != longer:
                return self.speak(text, name, target)
            with wave.open(str(target), "wb") as out:
                out.setparams((1, 2, 24000, 0, "NONE", "not compressed"))
                out.writeframes(b"\xff\x00\x01\xff" * 24000)
            return {"total_tokens": 10}

        self.gemini_synth.side_effect = speak
        self.cli("run", "--provider", "gemini", "--voice", "Charon")

        def snapshot():
            return {p: jobs.digest(p) for p in self.job.rglob("*") if p.is_file()}

        before = snapshot()
        parts = review_audio.review(self.job)["parts"]
        self.assertEqual(snapshot(), before)
        self.assertEqual(
            [(p["key"], p["chars"], p["seconds"], p["charsPerSec"]) for p in parts],
            [("01-00002", len(longer), 2, len(longer) / 2), ("01-00001", 12, 1, 12)],
        )

    def test_audio_review_separates_preview_standard_batch_and_missing_usage(self):
        self.cli("preview", "--provider", "openai")
        self.cli("preview", "--provider", "gemini")
        self.cli("run", "--provider", "gemini", "--voice", "Charon")
        path = self.job / "parts/01-00002.json"
        entry = jobs.read(path)
        entry["received"] = "linecue-test"
        entry["usage"].update(total_input_tokens=2, total_output_tokens=8)
        jobs.save(path, entry)
        usage = review_audio.review(self.job)["usage"]
        self.assertNotIn("partialUsage", usage["gemini:batch"])
        self.assertEqual(
            {k: (v["count"], v["total_tokens"]) for k, v in usage.items()},
            {
                "openai:preview": (3, 30),
                "gemini:preview": (3, 30),
                "gemini:standard": (1, 10),
                "gemini:batch": (1, 10),
            },
        )
        entry["usage"] = {}
        jobs.save(path, entry)
        self.assertEqual(review_audio.review(self.job)["usage"]["gemini:batch"]["missingUsage"], 1)

    def test_preview_then_produce(self):
        for _ in range(2):
            files = self.cli("preview", "--provider", "openai")["previews"]
            self.assertEqual(len(files), 3)
            self.assertTrue(all(Path(p).exists() for p in files.values()))
        self.assertEqual(self.synth.call_count, 3)
        self.assertEqual(len({c.args[0] for c in self.synth.call_args_list}), 1)
        self.assertFalse(self.align.called)
        with self.assertRaises(ValueError):
            self.cli("run")
        info = self.cli("run", "--provider", "openai", "--voice", "cedar")
        self.assertEqual(info["usage"]["total_tokens"], 50)
        self.assertEqual(self.synth.call_args_list[3].args[0], "这是二零一八年。天晴了。")
        timeline = jobs.read(self.job / "release/text/01.json")
        self.assertEqual(timeline["cues"][0]["text"], "这是2018年。")
        self.assertEqual(timeline["subsections"][1]["startSec"], timeline["cues"][2]["startSec"])
        self.assertNotIn("speechText", str(timeline))
        self.assertEqual(self.cli("run")["phase"], "ready")
        self.assertEqual(self.synth.call_count, 5)
        self.assertEqual(len(list(self.shelf.iterdir())), 0)

    def test_gemini_preview_and_resume(self):
        with patch.dict(os.environ, {"OPENAI_API_KEY": ""}):
            first = self.cli("preview", "--provider", "gemini")
            self.assertEqual((first["provider"], first["model"]), ("gemini", gemini.MODEL))
            self.assertEqual(list(first["previews"]), ["Charon", "Iapetus", "Algenib"])
            self.assertEqual(self.cli("status")["lastPreview"]["provider"], "gemini")
            self.assertEqual(self.cli("preview", "--provider", "gemini"), first)
            self.assertEqual(self.gemini_synth.call_count, 3)
            self.assertEqual(len({c.args[0] for c in self.gemini_synth.call_args_list}), 1)
            self.align.side_effect = voice.GlobalError("停机")
            with self.assertRaises(voice.GlobalError):
                self.cli("run", "--provider", "gemini", "--voice", "Charon")
            info = self.cli("status")
            self.assertEqual(
                (info["provider"], info["model"], info["voice"]), ("gemini", gemini.MODEL, "Charon")
            )
            with self.assertRaisesRegex(ValueError, "服务"):
                self.cli("run", "--provider", "openai")
            with self.assertRaisesRegex(ValueError, "音色"):
                self.cli("run", "--provider", "gemini", "--voice", "Iapetus")
            with patch.object(gemini, "MODEL", "changed"), self.assertRaisesRegex(ValueError, "模型"):
                self.cli("run")
            self.align.side_effect = self.times
            self.assertEqual(self.cli("run")["phase"], "ready")
            self.assertEqual(self.gemini_synth.call_count, 5)
            self.synth.assert_not_called()

    def test_preview_cache_separated_by_provider_and_model(self):
        names = ["--voices", "cedar", "marin", "alloy"]
        first = self.cli("preview", "--provider", "openai", *names)
        self.assertEqual(first["provider"], "openai")
        with patch.object(gemini, "VOICES", voice.VOICES):
            second = self.cli("preview", "--provider", "gemini", *names)
            self.assertNotEqual(first["previews"], second["previews"])
            with patch.object(gemini, "MODEL", "next"):
                third = self.cli("preview", "--provider", "gemini", *names)
            self.assertNotEqual(second["previews"], third["previews"])
            self.assertEqual(
                third["usage"], {"openai": {"total_tokens": 30}, "gemini": {"total_tokens": 60}}
            )
        self.assertEqual(self.gemini_synth.call_count, 6)
        self.assertEqual(self.synth.call_count, 3)

    def test_no_provider_fallback(self):
        with (
            patch.dict(os.environ, {"GEMINI_API_KEY": ""}),
            self.assertRaisesRegex(voice.GlobalError, "GEMINI_API_KEY"),
        ):
            self.cli("run", "--provider", "gemini", "--voice", "Iapetus")
        with self.assertRaises(ValueError):
            self.cli("preview", "--provider", "openai", "--voices", "cedar", "marin", "Charon")
        with self.assertRaises(ValueError):
            self.cli("run", "--provider", "gemini", "--voice", "cedar")
        self.synth.assert_not_called()
        self.gemini_synth.assert_not_called()

    def test_pre_provider_openai_job_resumes(self):
        self.align.side_effect = voice.GlobalError("停机")
        with self.assertRaises(voice.GlobalError):
            self.cli("run", "--provider", "openai", "--voice", "marin")
        state = jobs.state_of(self.job)
        del state["provider"], state["model"]
        jobs.save(self.job / "state.json", state)
        self.align.side_effect = self.times
        info = self.cli("run")
        self.assertEqual((info["provider"], info["model"]), ("openai", voice.MODEL))
        self.assertEqual(self.synth.call_count, 2)
        self.gemini_synth.assert_not_called()

    def test_retries_survive_restarts_and_continue_other_parts(self):
        def transient(text, *args):
            if "天晴" in text:
                raise TimeoutError()
            return self.speak(text, *args)

        self.synth.side_effect = transient
        for args in [("--provider", "openai", "--voice", "cedar"), ()]:
            with self.assertRaisesRegex(ValueError, "上限"):
                self.cli("run", *args)
            self.assertEqual(self.synth.call_count, 5)
            self.assertEqual(self.cli("status")["progress"]["failed"], ["01-00001"])
            self.assertFalse((self.job / "release/book.json").exists())
            with self.assertRaisesRegex(ValueError, "未完成"):
                self.cli("stage", "--shelf", self.shelf)
        self.synth.side_effect = self.speak
        self.assertEqual(self.cli("run", "--retry-failed")["phase"], "ready")
        self.assertEqual(self.synth.call_count, 6)

    def test_global_error_reuses_audio_and_locks_plan(self):
        self.align.side_effect = voice.GlobalError("模型不可用")
        with self.assertRaises(voice.GlobalError):
            self.cli("run", "--provider", "openai", "--voice", "marin")
        self.assertEqual(self.synth.call_count, 1)
        self.assertEqual(self.cli("status")["phase"], "paused")
        with self.assertRaises(ValueError):
            self.cli("run", "--provider", "openai", "--voice", "cedar")
        plan = self.job / "plan.json"
        original = plan.read_bytes()
        plan.write_bytes(original + b" ")
        with self.assertRaisesRegex(ValueError, "改变"):
            self.cli("run")
        plan.write_bytes(original)
        self.align.side_effect = self.times
        self.assertEqual(self.cli("run")["phase"], "ready")
        self.assertEqual(self.synth.call_count, 2)

    def test_two_pass_handoff_and_cleanup_scope(self):
        self.cli("run", "--provider", "openai", "--voice", "alloy")
        self.dest.mkdir()
        old = self.dest / "01.mp3"
        old.write_bytes(b"keep")
        unrelated = jobs.HOME / ("a" * 20)
        unrelated.mkdir()
        phase = self.cli("stage", "--shelf", self.shelf)
        self.assertFalse((self.dest / "book.json").exists())
        self.assertEqual((self.dest / "source.epub").read_bytes(), self.source.read_bytes())

        def inventory():
            files = []
            for key in phase["verify"]:
                data = (self.dest / key).read_bytes()
                files.append(
                    {"id": key, "path": key, "size": len(data), "md5": hashlib.md5(data).hexdigest()}
                )
            return {"folderId": "folder", "folderName": "山风", "files": files}

        def verify(report):
            with patch("sys.stdin", io.StringIO(json.dumps(report))):
                return self.cli("verify")

        for error in ("size", "md5", "duplicate", "missing"):
            report = inventory()
            if error == "missing":
                report["files"].pop()
            elif error == "duplicate":
                report["files"].append(report["files"][0])
            else:
                report["files"][0][error] = 42
            with self.assertRaises(ValueError):
                verify(report)
            self.assertTrue(self.job.is_dir())
            self.assertFalse((self.dest / "book.json").exists())
        before = inventory()
        phase = verify(before)
        self.assertTrue((self.dest / "book.json").is_file())
        self.assertEqual(phase["phase"], "published")
        with self.assertRaises(ValueError):
            verify(before)
        with self.assertRaises(ValueError):
            verify(dict(inventory(), folderId="different"))
        self.assertTrue(self.job.exists())
        self.assertEqual(verify(inventory())["phase"], "verified")
        self.assertFalse(self.job.exists())
        self.assertTrue(self.source.exists())
        self.assertTrue(unrelated.is_dir())
        self.assertEqual(old.read_bytes(), b"keep")

    def test_existing_file_and_symlink_are_preserved(self):
        self.cli("run", "--provider", "openai", "--voice", "alloy")
        self.dest.mkdir()
        old = self.dest / "source.epub"
        old.write_bytes(b"old")
        with self.assertRaisesRegex(ValueError, "未覆盖"):
            self.cli("stage", "--shelf", self.shelf)
        self.assertEqual(old.read_bytes(), b"old")
        self.assertEqual(len(list(self.dest.iterdir())), 1)
        attack = self.shelf / "outside"
        attack.symlink_to(self.root, target_is_directory=True)
        with self.assertRaisesRegex(ValueError, "链接"):
            self.cli("stage", "--shelf", self.shelf, "--folder", "outside")
        self.assertFalse((self.root / "source.epub").exists())
