"""Local setup. Keep only references in the settings file, never credential values."""

import argparse
import getpass
import http.client
import json
import os
import re
import subprocess
import sys
import tempfile
import warnings
from pathlib import Path

SETTINGS = Path.home() / ".config" / "linecue" / "settings.json"
VARIABLES = {"openai": "OPENAI_API_KEY", "gemini": "GEMINI_API_KEY"}
SERVICE = "LineCue Producer"


def settings():
    if not SETTINGS.exists():
        return {}
    try:
        data = json.loads(SETTINGS.read_text(encoding="utf-8"))
        if isinstance(data, dict):
            return data
    except (OSError, ValueError):
        pass
    raise ValueError("无法读取随句本机配置，保留原文件，请检查 settings.json")


def update(name, value):
    data = settings()
    data[name] = value
    SETTINGS.parent.mkdir(mode=0o700, parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory(dir=SETTINGS.parent) as tmp:
        path = Path(tmp) / "settings.json"
        path.write_text(json.dumps(data, ensure_ascii=False, indent=2), encoding="utf-8")
        path.chmod(0o600)
        path.replace(SETTINGS)


def vault(provider, new=None):
    # Explicit native backends only. Never fall back to a plaintext keyring.
    try:
        if sys.platform == "darwin":
            from keyring.backends.macOS import Keyring
        elif sys.platform == "win32":
            from keyring.backends.Windows import WinVaultKeyring as Keyring
        else:
            from keyring.backends.SecretService import Keyring
        store = Keyring()
        if new is not None:
            store.set_password(SERVICE, provider, new)
        value = store.get_password(SERVICE, provider)
        if value and (new is None or value == new):
            return value
    except Exception:  # noqa: BLE001 - avoid echoing platform-specific credential errors
        raise ValueError("系统凭据库访问失败，请先解锁或改用密钥文件") from None
    raise ValueError("系统凭据库不可用或未解锁，请解锁后重试，或使用现有密钥文件")


def checked(value):
    if not re.fullmatch(r"[A-Za-z0-9_.-]+", value):
        raise ValueError("密钥为空或格式异常，请检查所选来源")
    return value


def from_file(provider, path):
    # Read only the named variable or a single provider-specific key, never source a shell file.
    if not path.is_file():
        raise ValueError("密钥文件不存在或不是普通文件，请重新关联")
    if path.stat().st_size > 65536:
        raise ValueError("请指定小于 64 KiB 的密钥文件")
    content = path.read_text(encoding="utf-8-sig").strip()
    var = VARIABLES[provider]
    values = re.findall(rf"(?m)^[ \t]*(?:export[ \t]+)?{var}[ \t]*=[ \t]*(.*)$", content)
    if not values and content.startswith(("sk-",) if provider == "openai" else ("AI", "AQ")):
        return checked(content)
    if len(values) != 1:
        raise ValueError(f"文件中需有唯一的 {var} 或单行对应密钥")
    value = values[0].strip()
    if len(value) >= 2 and value[0] == value[-1] and value[0] in ('"', "'"):
        value = value[1:-1]
    return checked(value)


def source(provider):
    if os.environ.get(VARIABLES[provider], "").strip():
        return "environment"
    return settings().get(provider, {}).get("source", "missing")


def api_key(provider):
    origin = source(provider)
    if origin == "environment":
        return checked(os.environ[VARIABLES[provider]].strip())
    if origin == "keyring":
        return checked(vault(provider))
    if origin == "file":
        try:
            return from_file(provider, Path(settings()[provider]["path"]))
        except (OSError, UnicodeError, KeyError):
            raise ValueError(f"无法读取 {provider} 密钥文件，请重新关联") from None
    return ""


def prompt(provider):
    label = VARIABLES[provider]
    if sys.platform == "darwin":
        # Avoid an agent-controlled terminal or a secret in the process argument list.
        script = f'text returned of (display dialog "随句 · {label}（存入登录钥匙串）" default answer "" with hidden answer)'
        result = subprocess.run(
            ["/usr/bin/osascript", "-e", script], check=False, capture_output=True, text=True
        )
        if result.returncode:
            raise ValueError("已取消或无法显示本机密钥输入框")
        return checked(result.stdout.strip())
    if not sys.stdin.isatty():
        raise ValueError("请在用户自己操作的本机终端中输入密钥")
    with warnings.catch_warnings():
        warnings.simplefilter("error", getpass.GetPassWarning)
        return checked(getpass.getpass(f"{label}（输入隐藏，存入系统凭据库）: ").strip())


def probe(provider, key):
    import gemini
    import voice

    if provider == "openai":
        host, model = "api.openai.com", voice.MODEL
        route = "/v1/models/" + model
        headers = {"Authorization": "Bearer " + key}
    else:
        host, model = "generativelanguage.googleapis.com", gemini.MODEL
        route = "/v1beta/models/" + model
        headers = {"x-goog-api-key": key}
    conn = http.client.HTTPSConnection(host, timeout=15)
    try:
        conn.request("GET", route, headers=headers)
        response = conn.getresponse()
        if response.status != 200:
            raise ValueError(f"模型查询未通过 HTTP {response.status}，请检查权限、项目或网络")
        data = json.loads(response.read(262144))
        if not isinstance(data, dict) or data.get("id" if provider == "openai" else "name") not in (
            model,
            "models/" + model,
        ):
            raise ValueError("模型查询结果不匹配")
    except (http.client.HTTPException, OSError, json.JSONDecodeError, UnicodeError):
        raise ValueError("模型查询失败，请检查网络和服务状态") from None
    finally:
        conn.close()
    return {"modelVisible": model, "synthesisTested": False}


def main(argv=None):
    parser = argparse.ArgumentParser(description="随句安装配置，不接受明文密钥参数")
    commands = parser.add_subparsers(dest="action", required=True)
    commands.add_parser("status")
    commands.add_parser("local")
    drive = commands.add_parser("drive")
    drive.add_argument("folder", type=Path)
    drive.add_argument("shelf_id")
    for action in ("link", "enter", "check", "probe"):
        cmd = commands.add_parser(action)
        cmd.add_argument("provider", choices=VARIABLES)
        if action == "link":
            cmd.add_argument("path", type=Path)
    args = parser.parse_args(argv)
    if args.action == "local":
        update("delivery", {"mode": "local"})
    elif args.action == "drive":
        folder = args.folder.expanduser().resolve(strict=True)
        if not folder.is_dir() or not re.fullmatch(r"[\w-]+", args.shelf_id, re.ASCII):
            raise ValueError("请检查本机同步目录和云端书架 ID")
        update("delivery", {"mode": "drive", "folder": str(folder), "shelfId": args.shelf_id})
    elif args.action != "status":
        provider = args.provider
        if args.action in ("link", "enter") and source(provider) == "environment":
            raise ValueError("当前环境变量优先，请先检查它，不覆盖已有配置")
        if args.action == "link":
            path = args.path.expanduser().resolve(strict=True)
            from_file(provider, path)
            update(provider, {"source": "file", "path": str(path)})
        elif args.action == "enter":
            vault(provider, prompt(provider))
            update(provider, {"source": "keyring"})
        key = api_key(provider)
        if not key:
            raise ValueError(f"未配置 {VARIABLES[provider]}")
        if args.action == "probe":
            return probe(provider, key)
        return {"provider": provider, "source": source(provider), "readable": True}
    return {
        "credentials": {name: source(name) for name in VARIABLES},
        "delivery": settings().get("delivery", {"mode": "unconfigured"}),
    }


if __name__ == "__main__":
    os.umask(0o077)
    try:
        print(json.dumps(main(), ensure_ascii=False))
    except (OSError, EOFError, UnicodeError, getpass.GetPassWarning):
        sys.exit("本机配置失败，请检查文件、权限或交互终端")
    except ValueError as exc:
        sys.exit(str(exc))
