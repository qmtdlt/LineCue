"""Synthetic fixtures only. No production EPUB or external service required."""

import sys
import tempfile
import unittest
from io import BytesIO
from pathlib import Path
from zipfile import ZipFile

from PIL import Image

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / ".agents/skills/linecue-producer/scripts"))
from epub import char_map, parse_epub


class EpubTest(unittest.TestCase):
    def setUp(self):
        sandbox = tempfile.TemporaryDirectory()
        self.addCleanup(sandbox.cleanup)
        self.source = Path(sandbox.name) / "input.epub"
        self.cover = Path(sandbox.name) / "cover.jpg"

    def book(self, *bodies, picture=False, href=None, doctype=""):
        with ZipFile(self.source, "w") as z:
            z.writestr(
                "META-INF/container.xml",
                '<container><rootfiles><rootfile full-path="OPS/book.opf"/></rootfiles></container>',
            )
            items, refs = [], []
            if picture:
                img = BytesIO()
                Image.new("RGBA", (4, 6), "red").save(img, "PNG")
                z.writestr("OPS/书 封面.png", img.getvalue())
                items.append('<item id="c" href="书%20封面.png" properties="cover-image"/>')
            for i, body in enumerate(bodies):
                path = href or f"chapter{len(bodies) - i}.xhtml"
                z.writestr(
                    "OPS/" + path,
                    doctype + '<html xmlns="http://www.w3.org/1999/xhtml" '
                    'xmlns:epub="http://www.idpf.org/2007/ops"><body>' + body + "</body></html>",
                )
                items.append(f'<item id="p{i}" href="{path}"/>')
                refs.append(f'<itemref idref="p{i}"/>')
            z.writestr(
                "OPS/book.opf",
                '<package xmlns="http://www.idpf.org/2007/opf">'
                "<metadata><title>趣事</title><creator>小禾</creator></metadata>"
                f"<manifest>{''.join(items)}</manifest><spine>{''.join(refs)}</spine></package>",
            )
        return parse_epub(self.source, self.cover)

    def test_spine_title_pages_and_non_body(self):
        data = self.book(
            "<h1>版权信息</h1><p>出版者</p>",
            "<header>书名页</header><h1>前言</h1><p>序言正文。</p>",
            '<h1 id="a"><span>第一章</span><br/>小岛</h1>',
            '<p>啊！</p><h2 id="section">鸥</h2><p>“小鸟？”<a epub:type="noteref">①</a>走。</p>',
            '<h2 id="section">水</h2><p>海浪。<br/>水面。</p><p>书 籍 分 享 公 號：X Y Z</p>',
            '<h1 id="a">第二章</h1><p>晨风。</p><aside epub:type="footnote">注。</aside>'
            "<figure><figcaption>说明</figcaption></figure><script>ignore</script>",
            "<h1>后记</h1>",
            "<p>题外话。</p>",
            picture=True,
        )
        self.assertEqual((data["title"], data["author"]), ("趣事", "小禾"))
        with Image.open(self.cover) as cover:
            self.assertEqual((cover.format, cover.size), ("JPEG", (4, 6)))
        first, second = data["chapters"]
        self.assertEqual([first["title"], second["title"]], ["第一章 小岛", "第二章"])
        self.assertEqual([s["title"] for s in first["subsections"]], ["鸥", "水"])
        cues = first["cues"] + second["cues"]
        self.assertEqual(
            [c["originalText"] for c in cues], ["啊！", "“小鸟？”", "走。", "海浪。", "水面。", "晨风。"]
        )
        self.assertEqual(len({c["id"] for c in cues}), len(cues))
        self.assertIsNone(cues[0]["subsectionId"])
        self.assertEqual(cues[2]["subsectionId"], first["subsections"][0]["id"])
        self.assertNotEqual(cues[3]["paragraphId"], cues[4]["paragraphId"])
        self.assertTrue(any("推广" in w for w in data["warnings"]))

    def test_mapping_and_normalization(self):
        source = "我在2024年03月06日买了12个，\n总价是100.50元。"
        data = self.book("<h2>开场</h2><p>" + source + "温度37℃。占比20%。</p>")
        first, second, third = data["chapters"][0]["cues"]
        self.assertEqual(first["originalText"], source)
        self.assertEqual(first["speechText"], "我在二零二四年三月六日买了十二个， 总价是一百点五零元。")
        self.assertEqual(
            (second["speechText"], third["speechText"]), ("温度三十七摄氏度。", "占比百分之二十。")
        )
        self.assertEqual(char_map("12元", "十二元"), [[0, 2, 0, 2], [2, 3, 2, 3]])
        self.assertEqual(char_map("山🦊河", "山河"), [[0, 1, 0, 1], [1, 2, 1, 1], [2, 3, 1, 2]])

    def test_headingless_and_long(self):
        body = "天" * 250 + "，" + "地" * 400 + "。"
        data = self.book("<p>" + body + "</p>", "<p>前\n 后。</p>")
        self.assertEqual(len(data["chapters"]), 2)
        cues = data["chapters"][0]["cues"]
        self.assertEqual("".join(c["originalText"] for c in cues), body)
        self.assertTrue(all(len(c["originalText"]) <= 320 for c in cues))
        self.assertEqual(data["chapters"][1]["cues"][0]["speechText"], "前后。")
        self.assertFalse(self.cover.exists())
        self.assertTrue(data["warnings"])

    def test_paragraph_headings_and_repeated_years(self):
        data = self.book(
            "<p>前言</p><p>不读。</p><p>第一章 新年</p><p>第一节 风雪</p>"
            "<p>2010年到2011年，有过两次。<span hidden='hidden'>不用读</span>后来呢？</p>"
        )
        (chapter,) = data["chapters"]
        self.assertEqual(chapter["title"], "第一章 新年")
        self.assertEqual(chapter["subsections"][0]["title"], "第一节 风雪")
        self.assertEqual(
            [s["speechText"] for s in chapter["cues"]],
            ["二零一零年到二零一一年，有过两次。", "后来呢？"],
        )

    def test_non_content_and_unsafe_references(self):
        with self.assertRaisesRegex(ValueError, "未识别"):
            self.book("<h1>目录</h1><nav>列表</nav>")
        for href in ("../../outside.xhtml", "%2E%2E/%2E%2E/file", "https://example.org/p"):
            with self.subTest(href=href), self.assertRaisesRegex(ValueError, "范围"):
                self.book("<p>正文</p>", href=href)
        with self.assertRaisesRegex(ValueError, "实体"):
            self.book(
                "<p>&unknown;</p>",
                doctype='<!DOCTYPE html [<!ENTITY unknown SYSTEM "file:///nonexistent">]>',
            )
