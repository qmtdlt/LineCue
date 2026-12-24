"""用 macOS Tingting、FFmpeg 和生产端基础依赖，在仓库外创建可播放的临时书架。

~/.local/share/linecue/venv/bin/python ios/Tools/make_sample.py /tmp/LineCue-Preview-01
"""

import argparse
import subprocess
import sys
import tempfile
import wave
from array import array
from pathlib import Path
from zipfile import ZipFile, ZipInfo

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / ".agents/skills/linecue-producer/scripts"))
import epub
import jobs
import media

BOOKS = [
    ("岛上", "林舟", """
        <h1>第一章 末班船</h1>
        <p>那年夏天，我第一次一个人坐船回岛上。</p>
        <h2>旧码头</h2>
        <p>我赶到码头时，离开船还有2分钟。</p>
        <p>卖票的阿姨探出头来，朝我招了招手。</p>
        <p>她说，别跑啦，船长还在买西瓜呢。</p>
        <p>我沿着她指的方向望过去。</p>
        <p>一顶白帽子在瓜摊前弯下去，又直起来。</p>
        <p>他把每只瓜都敲了一遍。</p>
        <h2>海面上的灯</h2>
        <p>太阳落进海里的时候，船终于开了。</p>
        <p>船长切了西瓜，给每人分了一大块。</p>
        <p>我坐在船尾，看着岸上的灯一盏接一盏亮起来。</p>
        <p>其中有一盏，忽明忽暗，像在眨眼睛。</p>
        <p>我认出了外婆家的窗户。</p>
        <h1>第二章 窗边</h1>
        <p>外婆站在窗边，手指还按在电灯开关上。</p>
        <p>我问她，怎么知道我今天回来？</p>
        <p>她说，我每天都试试。</p>
    """),
    ("山间来信", "陈雨", """
        <h1>第一章 没有邮戳的信</h1>
        <h2>山脚</h2>
        <p>清晨6点，门缝里多了一封信。</p>
        <p>信封上只写着两个英文单词，Dear May。</p>
        <p>里面是一张手绘的地图。</p>
        <h2>向北走</h2>
        <p>我照着地图，穿过茶园，走了300米。</p>
        <p>山路尽头有一棵老梨树。</p>
        <p>一只蓝色的铁盒挂在最低的树枝上。</p>
        <h1>第二章 十年前的约定</h1>
        <p>盒底压着一张小学毕业照。</p>
        <p>照片背后有一行歪歪扭扭的字。</p>
        <p>十年以后，记得来这里见面。</p>
        <p>身后有人轻轻叫了我的名字。</p>
    """),
]


def write_epub(path, title, author, body):
    # 固定 ZIP 时间戳，重复生成时同一本书仍有相同的 ID。
    with ZipFile(path, "x") as archive:
        def add(name, text):
            archive.writestr(ZipInfo(name), text.encode())

        add("mimetype", "application/epub+zip")
        add("META-INF/container.xml", """
          <container version="1.0" xmlns="urn:oasis:names:tc:opendocument:xmlns:container">
            <rootfiles><rootfile full-path="book.opf" media-type="application/oebps-package+xml"/></rootfiles>
          </container>""")
        add("book.opf", f"""
          <package xmlns="http://www.idpf.org/2007/opf" version="3.0" unique-identifier="id">
            <metadata xmlns:dc="http://purl.org/dc/elements/1.1/">
              <dc:identifier id="id">linecue-sample-{title}</dc:identifier>
              <dc:title>{title}</dc:title><dc:creator>{author}</dc:creator><dc:language>zh</dc:language>
              <meta property="dcterms:modified">2026-01-01T00:00:00Z</meta>
            </metadata>
            <manifest>
              <item id="main" href="main.xhtml" media-type="application/xhtml+xml"/>
              <item id="toc" href="nav.xhtml" media-type="application/xhtml+xml" properties="nav"/>
            </manifest>
            <spine><itemref idref="main"/></spine>
          </package>""")
        nav = f'<nav epub:type="toc"><ol><li><a href="main.xhtml">{title}</a></li></ol></nav>'
        for name, content in (("main", body), ("nav", nav)):
            add(f"{name}.xhtml", f"""
              <html xmlns="http://www.w3.org/1999/xhtml" xmlns:epub="http://www.idpf.org/2007/ops">
                <head><title>{title}</title></head><body>{content}</body>
              </html>""")


def speak(tmp, cue):
    source, target = tmp / "line.aiff", tmp / (cue["id"] + ".wav")
    subprocess.run(["say", "-v", "Tingting", "-o", source, cue["speechText"]], check=True)
    subprocess.run(["ffmpeg", "-nostdin", "-v", "error", "-i", source, "-ac", "1",
                    "-ar", str(media.RATE), "-c:a", "pcm_s16le", target], check=True)
    with wave.open(str(target)) as stream:
        pcm = array("h", stream.readframes(stream.getnframes()))
    # 逐句单独朗读，以实际采样数计时，去掉静音尾巴对应的高亮。
    if max(map(abs, pcm), default=0) < 100:
        raise ValueError(f"语音为空 {cue['id']}")
    end = len(pcm) - next(i for i, v in enumerate(reversed(pcm)) if abs(v) > 30)
    return target, [{"id": cue["id"], "startSec": 0, "endSec": end / media.RATE}]


def make_book(folder, title, author, body):
    folder.mkdir()
    source = folder / "source.epub"
    write_epub(source, title, author, body)
    plan = epub.parse_epub(source, folder / "cover.jpg")
    jobs.validate_plan(plan)
    book = dict(schemaVersion=1, id=jobs.digest(source)[:20], title=title, author=author,
                sourceFile=source.name, coverFile=None, chapters=[])
    for index, chapter in enumerate(plan["chapters"], 1):
        audio, text = f"audio/{index:02d}.m4a", f"text/{index:02d}.json"
        with tempfile.TemporaryDirectory() as tmp:
            parts = [speak(Path(tmp), cue) for cue in chapter["cues"]]
            data = media.render_chapter(chapter, parts, folder / audio, None, title, author)
        jobs.save(folder / text, data)
        del data["cues"]
        book["chapters"].append(dict(data, audioFile=audio, textFile=text))
        print(title, chapter["title"], f"{data['durationSec']:.2f}s", flush=True)
    jobs.save(folder / "book.json", book)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("shelf", type=Path, help="仓库外尚不存在的目录")
    destination = parser.parse_args().shelf.expanduser().resolve()
    if destination.is_relative_to(ROOT) or destination.exists():
        parser.error("请指定仓库外尚不存在的目录")
    destination.mkdir(parents=True)
    for sample in BOOKS:
        make_book(destination / sample[0], *sample)
    print(destination)
