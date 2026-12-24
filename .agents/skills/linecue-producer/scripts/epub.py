"""Read-only EPUB ingestion. All member references stay inside the ZIP."""

import posixpath
import re
from difflib import SequenceMatcher
from io import BytesIO
from pathlib import Path
from urllib.parse import unquote, urlsplit
from zipfile import BadZipFile, ZipFile

from lxml import etree
from PIL import Image


def char_map(original: str, speech: str) -> list[list[int]]:
    """Half-open Unicode code point ranges [sourceStart, sourceEnd, speechStart, speechEnd]."""
    matches = SequenceMatcher(None, original, speech, autojunk=False)
    return [[i, j, a, b] for _, i, j, a, b in matches.get_opcodes()]


_DIGITS = "零一二三四五六七八九"


def _number(s):
    if len(s) > 8 or s.startswith("0"):
        return s.translate(str.maketrans("0123456789", _DIGITS))
    n = int(s)
    if n >= 10000:
        high, low = divmod(n, 10000)
        suffix = ("零" if low < 1000 else "") + _number(str(low)) if low else ""
        return _number(str(high)) + "万" + suffix
    result = ""
    for i, digit in enumerate(reversed(s)):
        if digit != "0":
            result = _DIGITS[int(digit)] + ("", "十", "百", "千")[i] + result
        elif result and not result.startswith("零"):
            result = "零" + result
    return result.removeprefix("一") if result.startswith("一十") else result


def _speak(text):
    text = re.sub(r"(?<=[\u3400-\u9fff])\s*\n\s*(?=[\u3400-\u9fff])", "", text)
    text = re.sub(r"\s+", " ", text)
    if not re.search(r"[\u3400-\u9fff]", text):
        return text

    def read(match):
        number, dot, decimal = match[1].partition(".")
        if len(number) == 4 and text[match.end() :].startswith("年"):
            return "".join(_DIGITS[int(n)] for n in number)
        if text[match.end() :].startswith(("月", "日")) and len(number) == 2:
            number = number.lstrip("0") or "0"
        value = _number(number)
        if dot:
            value += "点" + "".join(_DIGITS[int(n)] for n in decimal)
        return {"%": "百分之" + value, "℃": value + "摄氏度"}.get(match[2], value)

    return re.sub(r"([0-9]+(?:\.[0-9]+)?)([%℃]?)", read, text)


_END = re.compile(r"""(?:[。！？!?]+|\.(?=\s|$|[”’"']))[”’」』】）"']*""")
_DATE = re.compile(r"\d{4}年\d{1,2}月\d{1,2}日(?:初稿|修订|完稿|写于.*)?")
_AD = re.compile(
    r"(?:书籍分享|更多好书|请关注|关注)?(?:微信)?公[众眾]?[号號][:：]\S+|(?:https?://)?(?:www\.)?z-lib\.[a-z]+/?",
    re.IGNORECASE,
)


def _sentences(text):
    start = 0
    for end in [m.end() for m in _END.finditer(text)] + [len(text)]:
        sentence = text[start:end].strip()
        start = end
        while len(sentence) > 320:
            cut = max(sentence.rfind(ch, 100, 320) for ch in "，；：、,; ")
            cut = cut + 1 if cut >= 100 else 320
            yield sentence[:cut]
            sentence = sentence[cut:].lstrip()
        if re.search(r"\w", sentence):
            yield sentence


def _member(base, ref):
    url = urlsplit(ref)
    path = unquote(url.path)
    name = posixpath.normpath(posixpath.join(posixpath.dirname(base), path))
    if (
        url.scheme
        or url.netloc
        or not path
        or "\\" in name
        or "\0" in name
        or name.startswith(("/", "../"))
        or name in {"..", "."}
    ):
        raise ValueError("EPUB 文件引用超出书内范围")
    return name


def _xml(data):
    parser = etree.XMLParser(
        resolve_entities=False, load_dtd=False, no_network=True, remove_comments=True, remove_pis=True
    )
    try:
        root = etree.fromstring(data.replace(b"&nbsp;", b"&#160;"), parser)
    except etree.XMLSyntaxError as exc:
        raise ValueError(f"EPUB 的 XML 或 XHTML 无法解析，行 {exc.lineno}") from exc
    if next(root.iter(etree.Entity), None) is not None:
        raise ValueError("不支持包含自定义实体引用的 EPUB")
    for el in root.iter():
        el.tag = etree.QName(el).localname.lower()
    return root


_BLOCK = {
    "p",
    "section",
    "article",
    "div",
    "blockquote",
    "li",
    "ol",
    "ul",
    "header",
    "main",
    "h1",
    "h2",
    "h3",
    "h4",
    "h5",
    "h6",
    "pre",
}
_SKIP = {
    "nav",
    "script",
    "style",
    "noscript",
    "figure",
    "figcaption",
    "aside",
    "footer",
    "svg",
    "img",
    "audio",
    "video",
    "rt",
    "rp",
}
_NONBODY = {
    "frontmatter",
    "backmatter",
    "cover",
    "titlepage",
    "title-page",
    "copyright",
    "copyright-page",
    "toc",
    "preface",
    "foreword",
    "afterword",
    "bibliography",
    "index",
    "acknowledgments",
    "colophon",
    "footnote",
    "footnotes",
    "endnote",
    "endnotes",
    "noteref",
    "pagebreak",
    "caption",
    "figcaption",
}
_AUX_TITLE = re.compile(
    r"^(?:版权(?:信息|页|声明)?|目录|序言|前言|后记|跋|译后记|致谢|附录|参考文献|注释|索引|作者简介|内容简介|推荐序|自序|序|"
    r"copyright|contents|table of contents|foreword|preface|afterword|acknowledg[e]?ments|notes)"
    r"(?:$|[\s:：·—])",
    re.IGNORECASE,
)
_TYPE = "{http://www.idpf.org/2007/ops}type"
_BR = "\x00"  # XML forbids NUL, so this distinguishes <br/> from source-line wrapping.
_NUMBERED_HEADING = re.compile(r"^第[0-9一二三四五六七八九十百千零〇两]+([章节])(?:$|[\s：:—])")


def _skip(el):
    labels = (el.get(_TYPE, "") + " " + el.get("class", "")).lower().split()
    return (
        el.tag in _SKIP
        or bool(_NONBODY.intersection(labels))
        or re.search(r"(display\s*:\s*none|visibility\s*:\s*hidden)", el.get("style", ""), re.IGNORECASE)
        or "hidden" in el.attrib
        or el.get("aria-hidden") == "true"
        or el.get("role", "").removeprefix("doc-") in _NONBODY
    )


def _block(el, text):
    text = text.strip()
    tag = el.tag
    if tag == "p" and len(text) <= 80 and not re.search("[。！？]", text):
        numbered = _NUMBERED_HEADING.match(text)
        classes = el.get("class", "").lower().split()
        if numbered:
            tag = "h1" if numbered[1] == "章" else "h2"
        elif "chapter-title" in classes or _AUX_TITLE.fullmatch(text):
            tag = "h1"
        elif "section-title" in classes:
            tag = "h2"
    return tag, text.replace(_BR, " ").strip() if tag.startswith("h") else text


def _blocks(el):
    """Walk the visible flow once. Keep inline tails after skipped notes or figures."""
    text = el.text or ""
    for child in el:
        if not _skip(child):
            if child.tag in _BLOCK:
                if text.strip():
                    yield _block(el, text)
                text = ""
                yield from _blocks(child)
            else:
                text += "".join(_inline(child))
        text += child.tail or ""
    if text.strip():
        yield _block(el, text)


def _inline(el):
    yield _BR if el.tag == "br" else el.text or ""
    for child in el:
        if not _skip(child):
            yield from _inline(child)
        yield child.tail or ""


def _save_cover(data, dest):
    with Image.open(BytesIO(data), formats=("JPEG", "PNG", "WEBP", "GIF")) as im:
        if im.width * im.height > 30_000_000:
            raise ValueError("封面像素过多")
        im.thumbnail((2400, 2400))
        im.convert("RGB").save(dest, format="JPEG", quality=92)


def _read(zipfile, cover, warnings):
    members = zipfile.infolist()
    if len(members) > 20000 or len({f.filename for f in members}) != len(members):
        raise ValueError("EPUB 文件条目过多或重名")
    budget = 128 << 20

    def read(name):
        nonlocal budget
        try:
            size = zipfile.getinfo(name).file_size
        except KeyError as exc:
            raise ValueError(f"EPUB 缺失资源 {name!r}") from exc
        budget -= size
        if size > (32 << 20) or budget < 0:
            raise ValueError("EPUB 待解析资源过大")
        return zipfile.read(name)

    entry = _xml(read("META-INF/container.xml")).find(".//rootfile")
    if entry is None:
        raise ValueError("找不到 EPUB 根文件")
    opf = _member("", entry.get("full-path", ""))
    package = _xml(read(opf))
    title = (package.findtext("./metadata/title") or "").strip()
    author = "、".join((el.text or "").strip() for el in package.findall("./metadata/creator"))
    manifest = {el.get("id"): el for el in package.findall("./manifest/item")}
    meta = package.find('./metadata/meta[@name="cover"]')
    cover_id = meta.get("content") if meta is not None else "cover"
    picture = next(
        (el for el in manifest.values() if "cover-image" in el.get("properties", "").split()),
        manifest.get(cover_id),
    )
    if picture is not None:
        try:
            _save_cover(read(_member(opf, picture.get("href", ""))), cover)
        except (ValueError, OSError, Image.DecompressionBombError):
            warnings.append("封面读取失败，请检查封面图")
    else:
        warnings.append("未发现封面图")

    pages = []
    for ref in package.findall("./spine/itemref"):
        if ref.get("linear") == "no":
            continue
        item = manifest.get(ref.get("idref"))
        if item is None:
            raise ValueError("EPUB spine 引用了未知资源")
        if "nav" in item.get("properties", "").split():
            continue
        path = _member(opf, item.get("href", ""))
        if Path(path).stem.lower() in _NONBODY:
            continue
        page = _xml(read(path))
        body = page.find("body")
        if body is None:
            raise ValueError(f"EPUB 正文缺失 {path!r}")
        if _skip(body):
            continue
        label = (page.findtext("head/title") or "").strip()
        blocks = [
            (tag, text)
            for tag, text in _blocks(body)
            if not (tag.startswith("h") and text.strip() == title)
        ]
        if blocks and not (_AUX_TITLE.match(label) and not any(t == "h1" for t, _ in blocks)):
            pages.append((label, blocks))
    languages = [
        el.text.strip()[:35]
        for el in package.findall("./metadata/language")
        if el.text and el.text.strip()
    ][:8]
    return title, author, pages, languages


def parse_epub(source: Path, cover: Path) -> dict:
    warnings = []
    try:
        with ZipFile(source) as archive:
            title, author, pages, languages = _read(archive, cover, warnings)
    except BadZipFile as exc:
        raise ValueError("损坏的 EPUB 压缩包") from exc
    if not title:
        warnings.append("缺失书名，请核对文件名")
    ranks = [
        int(t[1])
        for _, blocks in pages
        for t, s in blocks
        if re.fullmatch(r"h[1-6]", t) and not _AUX_TITLE.match(s)
    ]
    level = min(ranks, default=1)
    if not ranks:
        warnings.append("正文未找到章节标题，已按阅读顺序分页，请核对目录")

    chapters = []
    chapter = section = None
    paragraph = skipped = 0
    skipped_titles = []
    skip_level = None
    for label, blocks in pages:
        fallback = label if label and label not in ("未知", title) else f"第{len(chapters) + 1}章"
        if not ranks:
            blocks = [("h1", fallback)] + blocks
        for tag, text in blocks:
            if re.fullmatch(r"h[1-6]", tag):
                rank = int(tag[1])
                if skip_level and rank > skip_level:
                    continue
                heading = " ".join(text.split())
                skip_level = rank if _AUX_TITLE.match(heading) else None
                if skip_level:
                    skipped_titles.append(heading)
                    continue
                if rank == level or chapter is None:
                    chapter = {
                        "id": f"ch{len(chapters) + 1:02}",
                        "title": heading,
                        "subsections": [],
                        "cues": [],
                    }
                    chapters.append(chapter)
                    section = None
                else:
                    section = f"{chapter['id']}-s{len(chapter['subsections']) + 1:02}"
                    chapter["subsections"].append({"id": section, "title": heading})
                continue
            if skip_level:
                continue
            if chapter is None:
                warning = "已跳过首个章节标题之前的文字，请核对"
                if warning not in warnings:
                    warnings.append(warning)
                continue
            for line in text.split(_BR):
                compact = "".join(line.split())
                if _AD.fullmatch(compact) or _DATE.fullmatch(compact):
                    skipped += 1
                    continue
                paragraph += 1
                for sentence in _sentences(line):
                    chapter["cues"].append(
                        {
                            "id": f"{chapter['id']}-c{len(chapter['cues']) + 1:05}",
                            "originalText": sentence,
                            "speechText": _speak(sentence),
                            "subsectionId": section,
                            "paragraphId": f"p{paragraph:05}",
                        }
                    )

    if skipped_titles:
        warnings.append("按标题跳过非正文篇目 · " + "、".join(skipped_titles))
    if skipped:
        warnings.append(f"已过滤 {skipped} 行疑似推广或独立落款日期，请核对")
    for ch in chapters:
        seen = {cue["subsectionId"] for cue in ch["cues"]}
        for s in ch["subsections"]:
            if s["id"] not in seen:
                warnings.append(f"{s['id']} 无可朗读内容，已跳过")
        ch["subsections"] = [s for s in ch["subsections"] if s["id"] in seen]
        if not ch["cues"]:
            warnings.append(f"{ch['id']} 无可朗读内容，已跳过")
    chapters = [ch for ch in chapters if ch["cues"]]
    if not chapters:
        raise ValueError("未识别可朗读正文，请检查 EPUB 的阅读顺序和标题")
    return {
        "title": title,
        "author": author,
        "declaredLanguages": languages,
        "chapters": chapters,
        "warnings": warnings,
    }
