"""No secrets, system credential store, network, or actual user directories."""

import json
import os
import sys
import tempfile
import unittest
from pathlib import Path
from unittest.mock import Mock, patch

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT))
sys.path.insert(0, str(ROOT / ".agents/skills/linecue-producer/scripts"))
import gemini
import linecue_config as config
import voice

import install


class SetupTests(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.home = Path(tmp.name)
        self.enterContext(patch.object(Path, "home", return_value=self.home))
        self.enterContext(patch.object(config, "SETTINGS", self.home / "private/settings.json"))
        self.enterContext(patch.dict(os.environ))
        for variable in config.VARIABLES.values():
            os.environ.pop(variable, None)
        self.vault = self.enterContext(patch.object(config, "vault"))
        self.conn = self.enterContext(patch("http.client.HTTPSConnection"))
        self.file = self.home / "my tokens.env"
        self.file.write_text('export OPENAI_API_KEY="sk-example"\nGEMINI_API_KEY=AI-fake\n')

    def test_fresh_setup_is_local_and_does_not_choose_a_provider(self):
        self.assertEqual(
            config.main(["status"]),
            {
                "credentials": {"openai": "missing", "gemini": "missing"},
                "delivery": {"mode": "unconfigured"},
            },
        )
        self.assertFalse(config.SETTINGS.exists())
        self.vault.assert_not_called()
        self.conn.assert_not_called()

    def test_file_references_preserve_both_providers_and_follow_rotation(self):
        for provider in ("openai", "gemini"):
            result = config.main(["link", provider, str(self.file)])
            self.assertTrue(result["readable"])
            self.assertNotIn("sk-example", json.dumps(result))
        self.assertEqual(voice.api_key("openai"), "sk-example")
        self.assertEqual(gemini.api_key("gemini"), "AI-fake")
        self.assertNotIn("sk-example", config.SETTINGS.read_text())
        self.assertNotIn("AI-fake", config.SETTINGS.read_text())
        self.file.write_text("sk-rotated")
        self.assertEqual(voice.api_key("openai"), "sk-rotated")
        with self.assertRaises(ValueError):
            config.api_key("gemini")
        self.file.unlink()
        with self.assertRaisesRegex(ValueError, "重新关联"):
            config.main(["check", "openai"])
        self.conn.assert_not_called()

    def test_reject_shell_expressions_and_duplicate_fields(self):
        for text in ("OPENAI_API_KEY=$(echo foo)", "OPENAI_API_KEY=a\nOPENAI_API_KEY=b"):
            self.file.write_text(text)
            with self.assertRaises(ValueError):
                config.main(["link", "openai", str(self.file)])
        self.assertFalse(config.SETTINGS.exists())

    def test_existing_environment_wins_without_changing_references(self):
        os.environ["OPENAI_API_KEY"] = "sk-env"
        self.assertEqual(config.main(["check", "openai"])["source"], "environment")
        with self.assertRaises(ValueError):
            config.main(["link", "openai", str(self.file)])
        self.assertFalse(config.SETTINGS.exists())

    def test_cancelled_input_preserves_settings(self):
        config.main(["link", "openai", str(self.file)])
        with (
            patch.object(config, "prompt", side_effect=ValueError("取消")),
            self.assertRaises(ValueError),
        ):
            config.main(["enter", "openai"])
        self.vault.assert_not_called()
        self.assertEqual(config.api_key("openai"), "sk-example")

    def test_keyring_not_plaintext(self):
        self.vault.return_value = "sk-example"
        with patch.object(config, "prompt", return_value="sk-example"):
            result = config.main(["enter", "openai"])
        self.vault.assert_any_call("openai", "sk-example")
        self.assertNotIn("sk-example", repr(result) + config.SETTINGS.read_text())
        self.assertEqual(config.main(["status"])["credentials"]["openai"], "keyring")

    def test_probe_is_read_only_and_never_echoes_credentials_or_responses(self):
        connection = self.conn.return_value
        response = connection.getresponse.return_value
        for provider, model, field in (("openai", voice.MODEL, "id"), ("gemini", gemini.MODEL, "name")):
            os.environ[config.VARIABLES[provider]] = "private"
            response.status = 200
            response.read.return_value = json.dumps({field: model}).encode()
            result = config.main(["probe", provider])
            self.assertEqual(result, {"modelVisible": model, "synthesisTested": False})
            method, route = connection.request.call_args.args
            self.assertEqual(method, "GET")
            self.assertTrue(route.endswith("/models/" + model))
            self.assertNotIn("private", route)
            response.status = 403
            response.read.return_value = b"private"
            with self.assertRaisesRegex(ValueError, "403") as error:
                config.main(["probe", provider])
            self.assertNotIn("private", str(error.exception))

    def test_drive_link_is_not_cloud_verification(self):
        config.main(["link", "openai", str(self.file)])
        shelf = self.home / "电子书"
        shelf.mkdir()
        result = config.main(["drive", str(shelf), "shelf_id"])
        self.assertEqual(result["delivery"]["folder"], str(shelf.resolve()))
        self.assertEqual(result["delivery"]["shelfId"], "shelf_id")
        self.assertEqual(config.main(["local"])["delivery"], {"mode": "local"})
        self.assertEqual(config.api_key("openai"), "sk-example")
        self.assertEqual(list(shelf.iterdir()), [])
        self.conn.assert_not_called()

    @patch.object(install, "dependencies")
    @patch.object(install.subprocess, "run")
    def test_install_repeat_and_conflict(self, run, dependencies):
        for agent in install.AGENTS:
            result = install.install(agent)
            target = Path(result["skill"])
            self.assertTrue(target.is_relative_to(self.home))
            self.assertTrue((target / "references/configure.md").is_file())
            self.assertTrue((target / "scripts/produce.py").is_file())
            self.assertFalse((target / "scripts/__pycache__").exists())
            self.assertEqual(install.install(agent), result)
            (target / "SKILL.md").write_text("user edits")
            with self.assertRaisesRegex(ValueError, "未覆盖"):
                install.install(agent)
            self.assertEqual((target / "SKILL.md").read_text(), "user edits")
        self.assertEqual(run.call_count, 6)
        self.assertEqual(dependencies.call_count, 6)

    def test_failed_check_does_not_expose_partial_skill(self):
        with (
            patch.object(install, "dependencies"),
            patch.object(install.subprocess, "run", Mock(side_effect=OSError("offline"))),
            self.assertRaises(OSError),
        ):
            install.install("codex")
        self.assertFalse((self.home / ".agents/skills/linecue-producer").exists())
