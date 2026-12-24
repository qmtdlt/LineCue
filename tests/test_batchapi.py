"""Exercise Gemini's file and batch protocols with a fully local transport."""

import io
import json
import os
import sys
import unittest
from pathlib import Path
from unittest.mock import Mock, patch
from urllib.parse import parse_qs, urlsplit

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / ".agents/skills/linecue-producer/scripts"))
import batchapi as api


def reply(data=b"", *, status=200, headers=None, missing=0):
    payload = data if isinstance(data, bytes) else json.dumps(data).encode()
    stream = io.BytesIO(payload)
    response = Mock(status=status, length=missing)
    response.getheader.side_effect = (headers or {}).get
    response.read.side_effect = stream.read
    response.readline.side_effect = stream.readline
    return response


class BatchApiTests(unittest.TestCase):
    def setUp(self):
        self.enterContext(patch("linecue_config.settings", return_value={}))
        self.enterContext(
            patch.dict(os.environ, {"GEMINI_API_KEY": "dummy-key", "GEMINI_TTS_MODEL": api.gemini.MODEL})
        )
        self.connect = self.enterContext(patch("batchapi.http.client.HTTPSConnection"))
        self.conn = self.connect.return_value

    def test_jsonl_keeps_narration_separate_from_style_and_voice(self):
        text = '第一段。\n第二段，"你好"。'
        line = api.request_line("part7", text, "Algenib")
        self.assertTrue(line.endswith(b"\n"))
        self.assertEqual(line.count(b"\n"), 1)
        self.assertNotIn(b"dummy-key", line)
        obj = json.loads(line)
        self.assertEqual(obj["key"], "part7")
        req = obj["request"]
        self.assertEqual(
            req["contents"],
            [{"role": "user", "parts": [{"text": text, "speechMetadata": {"style": api.gemini.STYLE}}]}],
        )
        config = req["generationConfig"]
        self.assertEqual(config["responseModalities"], ["AUDIO"])
        self.assertEqual(config["speechConfig"]["voiceConfig"], {"voice": "Algenib"})
        for body, voice in [("  ", "Algenib"), ("一", "unknown")]:
            with self.assertRaises(ValueError):
                api.request_line("part7", body, voice)
        self.connect.assert_not_called()

    def test_english_and_mixed_preview_match_batch_style(self):
        for text in ("The wind is rising.", "早安。Good morning!"):
            preview = api.gemini._payload(text, "Charon")["input"][0]["content"][0]
            style = preview["annotations"][0]["style"]
            self.assertEqual(style, api.gemini.ORIGINAL_LANGUAGE_STYLE)
            batch = json.loads(api.request_line("p1", text, "Charon"))["request"]
            self.assertEqual(batch["contents"][0]["parts"][0]["speechMetadata"]["style"], style)
            old = json.loads(api.request_line("p1", text, "Charon", legacy=True))["request"]
            self.assertEqual(old["contents"][0]["parts"][0]["speechMetadata"]["style"], api.gemini.STYLE)
        self.connect.assert_not_called()

    def test_resumable_upload_uses_byte_count_and_sends_key_only_for_start(self):
        path = "/upload/v1beta/files?upload_id=abc%2Bxyz"
        self.conn.getresponse.side_effect = [
            reply(headers={"X-Goog-Upload-URL": f"https://{api.HOST}{path}"}),
            reply({"file": {"name": "files/input"}}),
        ]
        data = api.request_line("part7", "试读。", "Algenib")
        self.assertEqual(api.upload("sample", data), "files/input")
        start, finish = self.conn.request.call_args_list
        method, target, body, headers = start.args
        self.assertEqual((method, target), ("POST", "/upload/v1beta/files"))
        self.assertEqual(json.loads(body), {"file": {"displayName": "sample.jsonl"}})
        self.assertEqual(headers["x-goog-api-key"], "dummy-key")
        self.assertEqual(headers["X-Goog-Upload-Header-Content-Length"], str(len(data)))
        self.assertEqual(headers["X-Goog-Upload-Command"], "start")
        self.assertEqual(headers["X-Goog-Upload-Protocol"], "resumable")
        method, target, body, headers = finish.args
        self.assertEqual((method, target, body), ("POST", path, data))
        self.assertNotIn("x-goog-api-key", headers)
        self.assertEqual(headers["X-Goog-Upload-Offset"], "0")
        self.assertEqual(headers["X-Goog-Upload-Command"], "upload, finalize")
        self.assertEqual(self.conn.close.call_count, 2)
        for call in self.connect.call_args_list:
            self.assertEqual(call.args[0], "generativelanguage.googleapis.com")

    def test_unsuitable_upload_url_never_receives_content(self):
        for url in (
            "",
            f"http://{api.HOST}/upload/v1beta/files",
            f"https://{api.HOST}.invalid/upload/v1beta/files",
            f"https://{api.HOST}@other.invalid/upload/v1beta/files",
            f"https://{api.HOST}/v1beta/models",
        ):
            with self.subTest(url=url):
                self.conn.reset_mock()
                self.conn.getresponse.return_value = reply(headers={"X-Goog-Upload-URL": url})
                with self.assertRaises(api.GlobalError):
                    api.upload("sample", b"private-text")
                self.conn.request.assert_called_once()
                self.assertNotIn("private-text", str(self.conn.request.call_args))

    def test_lost_create_response_recovered_by_matching_label_and_file_across_pages(self):
        def operation(name, label, source):
            return {
                "name": name,
                "metadata": {"displayName": label, "inputConfig": {"fileName": source}},
            }

        self.conn.getresponse.side_effect = [
            TimeoutError("sensitive transport details"),
            reply(
                {
                    "operations": [
                        operation("batches/a", "label", "files/other"),
                        operation("batches/b", "unrelated", "files/src"),
                    ],
                    "nextPageToken": "abc+/=",
                }
            ),
            reply({"operations": [operation("batches/c", "label", "files/src")]}),
            reply({"name": "batches/c", "done": False}),
        ]
        with self.assertRaises(api.GlobalError) as err:
            api.create("label", "files/src")
        self.assertNotIsInstance(err.exception, api.Rejected)
        self.assertNotIn("sensitive", str(err.exception))
        name = api.find("label", "files/src")
        self.assertEqual(name, "batches/c")
        self.assertFalse(api.poll(name)["done"])
        create, first, second, poll = self.conn.request.call_args_list
        self.assertEqual(
            create.args[:2], ("POST", f"/v1beta/models/{api.gemini.MODEL}:batchGenerateContent")
        )
        self.assertEqual(
            json.loads(create.args[2]),
            {"batch": {"displayName": "label", "inputConfig": {"fileName": "files/src"}}},
        )
        self.assertEqual([c.args[0] for c in (first, second, poll)], ["GET"] * 3)
        self.assertEqual(urlsplit(first.args[1]).path, "/v1beta/batches")
        self.assertEqual(parse_qs(urlsplit(second.args[1]).query)["pageToken"], ["abc+/="])
        self.assertEqual(poll.args[1], "/v1beta/batches/c")
        self.assertEqual(self.conn.close.call_count, 4)

    def test_recovery_requires_one_match(self):
        for count in (0, 2):
            self.conn.getresponse.return_value = reply(
                {
                    "operations": [
                        {"name": f"batches/{i}", "metadata": {"displayName": "label"}}
                        for i in range(count)
                    ]
                }
            )
            with self.assertRaises(api.GlobalError):
                api.find("label", "files/src")

    def test_download_is_lazy_and_preserves_individual_errors_and_keys(self):
        rows = [{"key": "two", "error": {"code": 13}}, {"key": "one", "response": {"candidates": []}}]
        result = reply(b"\n\n".join(api.encode(row) for row in rows))
        self.conn.getresponse.return_value = result
        stream = api.results("files/out")
        self.assertEqual(next(stream), rows[0])
        result.readline.assert_called_once_with(api.MAX_LINE + 1)
        self.assertEqual(list(stream), rows[1:])
        result.read.assert_not_called()
        self.assertEqual(
            self.conn.request.call_args.args[:2],
            ("GET", "/download/v1beta/files/out:download?alt=media"),
        )
        self.conn.close.assert_called_once()

    def test_download_does_not_accept_partial_or_invalid_records(self):
        for bad in (reply(b"{}\n", missing=10), reply(b"[]\n"), reply(b'{"key":'), reply(b"123456789")):
            with patch.object(api, "MAX_LINE", 8):
                self.conn.getresponse.return_value = bad
                with self.assertRaises(api.GlobalError):
                    list(api.results("files/out"))
        self.assertEqual(self.conn.close.call_count, 4)

    def test_distinguishes_explicit_rejection_from_uncertain_create(self):
        for status in (400, 403, 408, 429, 500, 503):
            with self.subTest(status=status):
                self.conn.getresponse.return_value = reply({"message": "private-text"}, status=status)
                with self.assertRaises(api.GlobalError) as err:
                    api.create("label", "files/src")
                self.assertEqual(isinstance(err.exception, api.Rejected), status in (400, 403, 429))
                self.assertNotIn("private-text", str(err.exception))
                self.assertNotIn("dummy-key", str(err.exception))

    def test_validate_ids_and_do_not_guess_after_invalid_create_response(self):
        for name in ("files/other", "batches/..", "batches/a/b", "batches/a?alt=media"):
            with self.assertRaises(api.GlobalError):
                api.poll(name)
        self.connect.assert_not_called()
        for bad in (b"broken", b"[]", {"name": "files/bad"}, {}):
            self.conn.getresponse.return_value = reply(bad)
            with self.assertRaises(api.GlobalError) as err:
                api.create("label", "files/src")
            self.assertNotIsInstance(err.exception, api.Rejected)
        self.conn.getresponse.return_value = reply({"name": "batches/new"})
        self.assertEqual(api.create("label", "files/src"), "batches/new")

    def test_invalid_configuration_stops_before_connecting(self):
        for env in ({"GEMINI_API_KEY": ""}, {"GEMINI_TTS_MODEL": "other-model"}):
            with patch.dict(os.environ, env), self.assertRaises(api.GlobalError):
                api.poll("batches/valid")
        self.connect.assert_not_called()
