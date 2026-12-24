"""Integration tests using expendable tones, never the user's audio or books."""

import json
import math
import shutil
import subprocess
import sys
import tempfile
import unittest
import wave
from array import array
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / ".agents/skills/linecue-producer/scripts"))
from media import _layout, render_chapter


def cue(number, para, section=None):
    return {
        "id": number,
        "originalText": f"第{number}次",
        "speechText": "朗读稿",
        "paragraphId": para,
        "subsectionId": section,
    }


def span(number, start, end):
    return {"id": number, "startSec": start, "endSec": end}


def write_wav(path, frames=24000, rate=24000):
    tone = array("h", (int(7500 * math.sin(i * 2 * math.pi * 320 / rate)) for i in range(frames)))
    if sys.byteorder != "little":
        tone.byteswap()
    with wave.open(str(path), "wb") as wav:
        wav.setparams((1, 2, rate, 0, "NONE", "not compressed"))
        wav.writeframes(tone.tobytes())


class RenderTests(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.root = Path(tmp.name)
        self.wav = self.root / "tone.wav"
        self.target = self.root / "audio" / "01.m4a"
        write_wav(self.wav)
        self.chapter = {"id": "ch01", "title": "第一章", "subsections": [], "cues": [cue(1, 1)]}

    def render(self, spans, cover=None):
        return render_chapter(
            self.chapter, [(self.wav, s) for s in spans], self.target, cover, "一本书", "作者"
        )

    def test_display_reflows_source_lines_without_changing_the_plan(self):
        source = "I\nwalked away \r\n  and waved. 风\n起了，\n海 面亮了。"
        self.chapter["cues"][0]["originalText"] = source
        data, _ = _layout(self.chapter, [(self.wav, [span(1, 0.5, 1)])])
        self.assertEqual(data["cues"][0]["text"], "I walked away and waved. 风起了，海 面亮了。")
        self.assertEqual(self.chapter["cues"][0]["originalText"], source)

    def probe(self):
        return json.loads(
            subprocess.check_output(
                [
                    "ffprobe",
                    "-v",
                    "error",
                    "-show_format",
                    "-show_chapters",
                    "-show_streams",
                    "-of",
                    "json",
                    str(self.target),
                ]
            )
        )

    @unittest.skipUnless(shutil.which("ffmpeg") and shutil.which("ffprobe"), "需要 FFmpeg")
    def test_chapter_markers_and_decoded_audio(self):
        cover = self.root / "封面 10%.jpg"
        subprocess.run(
            [
                "ffmpeg",
                "-v",
                "error",
                "-f",
                "lavfi",
                "-i",
                "color=blue:s=48x48",
                "-frames:v",
                "1",
                "-update",
                "1",
                str(cover),
            ],
            check=True,
        )
        self.chapter.update(
            cues=[cue(1, 1, "a"), cue(2, 1, "a"), cue(3, 2, "a"), cue(4, 3, "b")],
            subsections=[{"id": "a", "title": "一#;=节"}, {"id": "b", "title": "二节"}],
        )
        data = self.render(
            [[span(1, 0.28, 0.44), span(2, 0.52, 0.95)], [span(3, 0.01, 0.95)], [span(4, 0, 1)]], cover
        )
        self.assertEqual(data["durationSec"], 3.85)
        self.assertEqual([c["startSec"] for c in data["cues"]], [0.28, 0.52, 1.2, 2.85])
        self.assertEqual([s["startSec"] for s in data["subsections"]], [0.28, 2.85])
        self.assertEqual(data["cues"][1]["text"], "第2次")
        self.assertNotIn("speechText", data["cues"][1])

        info = self.probe()
        self.assertTrue(any(s["disposition"]["attached_pic"] for s in info["streams"]))
        (stream,) = [s for s in info["streams"] if s["codec_type"] == "audio"]
        self.assertEqual((stream["codec_name"], stream["channels"]), ("aac", 1))
        tags = info["format"]["tags"]
        self.assertEqual((tags["title"], tags["album"], tags["artist"]), ("第一章", "一本书", "作者"))
        self.assertEqual(
            [(s["tags"]["title"], float(s["start_time"])) for s in info["chapters"]][-2:],
            [("一#;=节", 0.28), ("二节", 2.85)],
        )
        audio = array(
            "h",
            subprocess.check_output(
                ["ffmpeg", "-v", "error", "-i", str(self.target), "-map", "0:a", "-f", "s16le", "-"]
            ),
        )
        if sys.byteorder != "little":
            audio.byteswap()
        for second, sounding in [(1.1, False), (1.23, True), (2.82, False), (2.88, True)]:
            start = round(second * 24000)
            self.assertEqual(max(audio[start : start + 240]) > 2000, sounding)

    @unittest.skipUnless(shutil.which("ffmpeg") and shutil.which("ffprobe"), "需要 FFmpeg")
    def test_submillisecond_offsets_no_sections_or_cover(self):
        frames = 4801
        write_wav(self.wav, frames)
        self.chapter["cues"] = [cue(i, 1) for i in range(25)]
        data = self.render([[span(i, 0, frames / 24000)] for i in range(25)])
        self.assertEqual(data["cues"][-1]["startSec"], 24 * frames / 24000)
        self.assertEqual(data["durationSec"], 25 * frames / 24000)
        self.assertFalse(self.probe()["chapters"])

    def test_preserve_onset_at_recording_boundary(self):
        data, _ = _layout(self.chapter, [(self.wav, [span(1, 0.08, 0.92)])])
        self.assertEqual(data["cues"][0]["startSec"], 0)
        with wave.open(str(self.wav), "rb") as wav:
            pcm = wav.readframes(24000)
        with wave.open(str(self.wav), "wb") as wav:
            wav.setparams((1, 2, 24000, 0, "NONE", "not compressed"))
            wav.writeframes(bytes(10560) + pcm[10560:])
        # 220 ms quiet, then speech. The first cue can use the full lead-in.
        data, _ = _layout(self.chapter, [(self.wav, [span(1, 0.32, 0.92)])])
        self.assertEqual(data["cues"][0]["startSec"], 0.12)

    def test_short_quiet_after_breath(self):
        self.chapter["cues"] = [cue(1, 1), cue(2, 1)]
        with wave.open(str(self.wav), "rb") as wav:
            tone = wav.readframes(24000)
        with wave.open(str(self.wav), "wb") as wav:
            wav.setparams((1, 2, 24000, 0, "NONE", "not compressed"))
            # Quiet at 0.66–0.74, then first syllable 60 ms before the model's estimate.
            wav.writeframes(tone[:31680] + bytes(3840) + tone[35520:])
        data, _ = _layout(self.chapter, [(self.wav, [span(1, 0, 0.25), span(2, 0.8, 1)])])
        self.assertEqual(data["cues"][1]["startSec"], 0.66)

    def test_touching_cues_only_shift_across_confirmed_silence(self):
        self.chapter["cues"] = [cue(1, 1), cue(2, 1)]
        parts = [(self.wav, [span(1, 0, 0.8), span(2, 0.8, 1)])]
        data, _ = _layout(self.chapter, parts)
        self.assertEqual(data["cues"][1]["startSec"], 0.8)
        with wave.open(str(self.wav), "rb") as wav:
            tone = wav.readframes(24000)
        with wave.open(str(self.wav), "wb") as wav:
            wav.setparams((1, 2, 24000, 0, "NONE", "not compressed"))
            wav.writeframes(tone[:19200] + bytes(14400) + tone[33600:])
        data, _ = _layout(self.chapter, parts)
        self.assertEqual(data["cues"][0]["endSec"], 0.6)
        self.assertEqual(data["cues"][1]["startSec"], 0.6)

    def test_drawn_out_syllable_after_long_pause(self):
        self.chapter["cues"] = [cue(1, 1), cue(2, 1)]
        write_wav(self.wav, frames=48000)
        with wave.open(str(self.wav), "rb") as wav:
            tone = wav.readframes(48000)
        with wave.open(str(self.wav), "wb") as wav:
            wav.setparams((1, 2, 24000, 0, "NONE", "not compressed"))
            wav.writeframes(tone[:12000] + bytes(36000) + tone[48000:])
        data, _ = _layout(self.chapter, [(self.wav, [span(1, 0, 0.25), span(2, 1.42, 1.95)])])
        self.assertEqual(data["cues"][1]["startSec"], 0.90)

    def test_seek_uses_quiet_gap_before_initial_syllable_only(self):
        self.chapter.update(cues=[cue(1, 1), cue(2, 1, "a")], subsections=[{"id": "a", "title": "小节"}])
        spans = [span(1, 0, 0.2), span(2, 0.8, 1)]
        parts = [(self.wav, spans)]
        data, _ = _layout(self.chapter, parts)
        self.assertEqual(data["cues"][1]["startSec"], 0.8)  # Unbroken tone.
        with wave.open(str(self.wav), "rb") as wav:
            pcm = bytearray(wav.readframes(24000))
        # First syllable starts at 0.72, 80 ms before the alignment.
        pcm[2 * 7200 : 2 * 17280] = bytes(2 * (17280 - 7200))
        with wave.open(str(self.wav), "wb") as wav:
            wav.setparams((1, 2, 24000, 0, "NONE", "not compressed"))
            wav.writeframes(pcm)
        data, _ = _layout(self.chapter, parts)
        self.assertEqual(data["cues"][1]["startSec"], 0.62)
        self.assertEqual(data["subsections"][0]["startSec"], 0.62)
        self.assertEqual(spans[1]["startSec"], 0.8)  # Cached alignment unchanged.
        spans[0]["endSec"] = 0.69
        data, _ = _layout(self.chapter, parts)
        self.assertEqual(data["cues"][1]["startSec"], 0.8)  # Too short for a safe lead-in.

    def test_refuses_partial_or_invalid_input(self):
        self.target.parent.mkdir()
        self.target.write_bytes(b"previous")
        for spans in ([], [[]], [[span(1, 0.1, 1.1)]], [[span(1, 0.1, 0.1)]], [[span(2, 0, 1)]]):
            with self.subTest(spans=spans), self.assertRaises(ValueError):
                self.render(spans)
        write_wav(self.wav, rate=16000)
        with self.assertRaises(ValueError):
            self.render([[span(1, 0, 1)]])
        self.assertEqual(self.target.read_bytes(), b"previous")

    @unittest.skipUnless(shutil.which("ffmpeg") and shutil.which("ffprobe"), "需要 FFmpeg")
    def test_truncated_wav_does_not_publish(self):
        self.wav.write_bytes(self.wav.read_bytes()[:-4])
        with self.assertRaises(ValueError):
            self.render([[span(1, 0, 1)]])
        self.assertFalse(self.target.exists())


if __name__ == "__main__":
    unittest.main()
