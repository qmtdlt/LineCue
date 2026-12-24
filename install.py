"""Install the LineCue skill for the current agent. No account operations."""

import argparse
import json
import os
import shutil
import subprocess
import sys
import tempfile
from pathlib import Path

ROOT = Path(__file__).resolve().parent
SOURCE = ROOT / ".agents" / "skills" / "linecue-producer"
AGENTS = {"codex": ".agents", "claude": ".claude", "gemini": ".gemini"}
VENV = Path.home() / ".local" / "share" / "linecue" / "venv"
PYTHON = VENV / ("Scripts/python.exe" if os.name == "nt" else "bin/python")


def dependencies():
    for tool in ("ffmpeg", "ffprobe"):
        if not shutil.which(tool):
            raise ValueError(f"缺少 {tool}，按 INSTALL.md 补齐 FFmpeg 并重试")
        subprocess.run([tool, "-version"], check=True, stdout=subprocess.DEVNULL)
    if not PYTHON.is_file():
        if VENV.exists() and any(VENV.iterdir()):
            raise ValueError("已有不完整的虚拟环境，保留原目录，请先排查")
        subprocess.run(["uv", "venv", "--python", "3.12", str(VENV)], check=True)
    subprocess.run([PYTHON, "-c", "import sys; sys.exit(sys.version_info[:2] != (3, 12))"], check=True)
    packages = ["uv", "pip", "install", "--python", PYTHON]
    if sys.platform != "darwin":
        packages.extend(["--torch-backend", "cpu"])
    subprocess.run([*packages, "-r", SOURCE / "scripts" / "alignment-requirements.txt"], check=True)
    subprocess.run(["uv", "pip", "check", "--python", PYTHON], check=True)


def payload():
    files = [Path("SKILL.md"), Path("agents/openai.yaml"), Path("scripts/check-drive.js")]
    files += [Path("scripts") / name for name in ("requirements.txt", "alignment-requirements.txt")]
    for folder, pattern in (("scripts", "*.py"), ("references", "*.md")):
        files.extend(path.relative_to(SOURCE) for path in (SOURCE / folder).glob(pattern))
    for path in files:
        item = SOURCE / path
        if not item.is_file() or item.is_symlink() or item.resolve() != item:
            raise ValueError(f"缺失或非普通文件 {path}")
    return files


def install(agent):
    dest = Path.home() / AGENTS[agent] / "skills" / SOURCE.name
    files = payload()
    if dest.is_symlink():
        raise ValueError("目标为符号链接，请先核对来源，不自动替换")
    if dest.exists():
        existing = {
            f.relative_to(dest)
            for f in dest.rglob("*")
            if f.is_symlink() or (f.is_file() and "__pycache__" not in f.parts and f.name != ".DS_Store")
        }
        if existing != set(files) or any(
            (dest / f).is_symlink() or (dest / f).read_bytes() != (SOURCE / f).read_bytes()
            for f in files
        ):
            raise ValueError("已有不同版本或本地改动，未覆盖。按 INSTALL.md 核对并备份后重试")
    print("正在检查 FFmpeg、Python 和依赖", flush=True)
    dependencies()
    dest.parent.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory(dir=dest.parent, prefix=".linecue-") as tmp:
        candidate = Path(tmp) / SOURCE.name
        for rel in files:
            (candidate / rel).parent.mkdir(parents=True, exist_ok=True)
            shutil.copyfile(SOURCE / rel, candidate / rel)
        print("正在加载千问对齐模型，首次下载约 1.8 GB", flush=True)
        subprocess.run([PYTHON, "-B", candidate / "scripts" / "selfcheck.py"], check=True, cwd=candidate)
        if not dest.exists():
            candidate.rename(dest)
    return {"runtime": "ok", "skill": str(dest), "python": str(PYTHON), "next": "configure"}


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description="安装随句生产 Skill 及本地环境")
    parser.add_argument("--agent", required=True, choices=AGENTS)
    args = parser.parse_args()
    os.umask(0o077)
    for variable in ("OPENAI_API_KEY", "GEMINI_API_KEY", "PYTHONHOME", "PYTHONPATH"):
        os.environ.pop(variable, None)
    try:
        print(json.dumps(install(args.agent), ensure_ascii=False))
    except (OSError, ValueError) as exc:
        sys.exit(str(exc))
    except subprocess.CalledProcessError:
        sys.exit("安装自检未通过，请按上方失败步骤修复后重跑。未进入账号配置。")
