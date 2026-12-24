"""Smoke-test the actual production imports, EPUB parser and aligner without any accounts."""

import os
import subprocess
import sys
import tempfile
from pathlib import Path
from zipfile import ZipFile


def main():
    for tool in ("ffmpeg", "ffprobe"):
        subprocess.run([tool, "-version"], check=True, stdout=subprocess.DEVNULL)
    with tempfile.TemporaryDirectory() as tmp:
        os.environ["LINECUE_HOME"] = str(Path(tmp) / "tasks")
        import keyring  # noqa: F401
        import produce
        import production
        import websockets.sync.client  # noqa: F401

        sample = Path(tmp) / "sample.epub"
        with ZipFile(sample, "w") as book:
            book.writestr(
                "META-INF/container.xml",
                '<container><rootfiles><rootfile full-path="a.opf"/></rootfiles></container>',
            )
            book.writestr(
                "a.opf",
                '<package><manifest><item id="a" href="a.xhtml"/></manifest>'
                '<spine><itemref idref="a"/></spine></package>',
            )
            book.writestr("a.xhtml", "<html><body><h1>第一章</h1><p>晨光。微风。</p></body></html>")
        result = produce.main(["prepare", str(sample)])
        if result["phase"] != "prepared" or result["chapters"][0]["sentences"] != 2:
            sys.exit("样书解析失败")
        production.voice.prepare_aligner()
    print("已通过 FFmpeg、样书解析和对齐模型加载检查。未调用语音服务或云盘。")


if __name__ == "__main__":
    try:
        main()
    except (RuntimeError, ValueError, OSError) as exc:
        sys.exit(str(exc))
