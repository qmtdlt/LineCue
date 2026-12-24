"""Offline checks for switching paused jobs to larger Gemini Batch requests."""

import copy
import sys
import tempfile
import unittest
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / ".agents/skills/linecue-producer/scripts"))
import batchplan
import jobs


def cue(number, length=5, *, section=None, paragraph=None):
    return {
        "id": f"c{number}",
        "paragraphId": paragraph if paragraph is not None else number,
        "subsectionId": section,
        "speechText": "读" * length,
        "originalText": "原文",
    }


class BatchPlanTests(unittest.TestCase):
    def setUp(self):
        scratch = tempfile.TemporaryDirectory()
        self.addCleanup(scratch.cleanup)
        self.job = Path(scratch.name)
        self.parts = self.job / "parts"
        self.parts.mkdir()
        self.cues = [cue(i) for i in range(1, 9)]
        self.plan = {"chapters": [{"cues": self.cues}]}

    def legacy(self, n, attempts, *, audio=False, complete=False):
        file = self.parts / f"01-{n:05d}.json"
        entry = {"attempts": attempts}
        if audio:
            wav = file.with_suffix(".wav")
            wav.write_bytes(b"synthetic cache")
            entry["sha256"] = jobs.digest(wav)
        if complete:
            entry["boundaries"] = [{"id": f"c{n}"}]
        jobs.save(file, entry)
        return file

    def test_preserves_chapter_order_whole_fragments_and_paragraph_breaks(self):
        # The old 320-char fragment limit splits this paragraph after c1.
        # c2+c3 fit the next fragment, which must stay whole.
        first = [
            cue(1, 310, paragraph=1),
            cue(2, 150, paragraph=1),
            cue(3, 160, paragraph=1),
            cue(4, 290),
            cue(5, 10),
            cue(6, 10, section="a"),
            cue(7, 10, section="b"),
        ]
        plan = {"chapters": [{"cues": first}, {"cues": [cue(8), cue(9)]}]}
        original = copy.deepcopy(plan)
        a, b = batchplan.build(self.job, plan)
        self.assertEqual([len(part) for _, part in a], [1, 3, 1, 1, 1])
        self.assertEqual([c for _, part in a for c in part], first)
        self.assertEqual(batchplan.transcript(a[1][1]), "读" * 310 + "\n" + "读" * 290)
        self.assertEqual(b, [("02-b00001", [cue(8), cue(9)])])
        self.assertEqual(plan, original)
        self.assertFalse(list(self.parts.iterdir()))

    def test_preserves_existing_keys_retries_and_cached_audio_across_restarts(self):
        self.legacy(1, 1, audio=True, complete=True)
        self.legacy(2, 0)  # Interrupted by a project-wide quota error.
        self.legacy(4, 4)
        self.legacy(5, 1, audio=True)  # Alignment pending.
        self.legacy(7, 1)
        expected = [
            ("01-00001", self.cues[:1]),
            ("01-b00001", self.cues[1:3]),
            ("01-00004", self.cues[3:4]),
            ("01-00005", self.cues[4:5]),
            ("01-b00002", self.cues[5:6]),
            ("01-00007", self.cues[6:7]),
            ("01-b00003", self.cues[7:]),
        ]
        self.assertEqual(batchplan.build(self.job, self.plan), [expected])
        jobs.save(self.parts / "01-b00001.json", {"attempts": 1})
        self.legacy(5, 2, audio=True, complete=True)
        self.assertEqual(batchplan.build(self.job, self.plan), [expected])

    def test_cache_must_match_audio_and_exact_cue_sequence(self):
        file = self.legacy(1, 1, audio=True, complete=True)
        entry = jobs.read(file)
        for boundaries in ([], [{"id": "c2"}], [{"id": "c1"}, {"id": "c2"}]):
            jobs.save(file, {**entry, "boundaries": boundaries})
            with self.assertRaisesRegex(ValueError, "时间轴"):
                batchplan.build(self.job, self.plan)
        jobs.save(file, entry)
        wav = file.with_suffix(".wav")
        wav.write_bytes(b"changed")
        with self.assertRaisesRegex(ValueError, "缓存音频"):
            batchplan.build(self.job, self.plan)
        wav.unlink()
        with self.assertRaisesRegex(ValueError, "缓存音频"):
            batchplan.build(self.job, self.plan)
        file.unlink()
        wav.write_bytes(b"orphaned")
        with self.assertRaisesRegex(ValueError, "缓存音频"):
            batchplan.build(self.job, self.plan)


if __name__ == "__main__":
    unittest.main()
