"""Validate the image files selected by the offline gallery, with strict XML parsing and full PNG decoding."""

import json
import re
import sys
import xml.etree.ElementTree as ET
from pathlib import Path

try:
    from PIL import Image
except ImportError:
    sys.exit("图册资源校验需要 Python 3 和 Pillow，请在当前 Python 环境中安装 Pillow。")


def require(condition, message):
    if not condition:
        raise ValueError(message)


SVG = "{http://www.w3.org/2000/svg}"


def capture_source(file):
    capture = ET.parse(file).getroot()
    desktop = capture.find(".//*[@id='d05-desktop']")
    outside = next((p.get("d", "") for p in capture.iter(SVG + "path")
                    if p.get("fill-rule") == "evenodd" and p.get("d", "").startswith("M0 0h1440v810H0z ")), "")
    match = re.fullmatch(r"M0 0h1440v810H0z M([0-9]+) ([0-9]+)v([0-9]+)h([0-9]+)v-([0-9]+)z", outside)
    require(desktop is not None and match and match.group(3) == match.group(5), "未识别截图中的桌面与选区")
    x, y, h, w, _ = match.groups()
    return desktop, [x, y, w, h]


def check_capture_crop(svg, source_file):
    desktop, bounds = capture_source(source_file)
    used_desktop = svg.find(".//*[@id='d05-desktop']")
    require(used_desktop is not None and ET.tostring(used_desktop).strip() == ET.tostring(desktop).strip(),
            "原图与标注或贴图中的底图不一致")
    crops = [part for part in svg.iter(SVG + "svg") if part.find(f"{SVG}use[@href='#d05-desktop']") is not None]
    require(len(crops) == 1 and crops[0].get("viewBox", "").split() == bounds, "标注或贴图未使用完整的截图选区")


def check_d05(file, svg, entry):
    """The closed state is the reference desktop for each appearance."""
    suffix = "-alt.svg" if file.stem.endswith("-alt") else ".svg"
    clean = ET.parse(entry.get("desktopFile", file.with_name("D05-08" + suffix))).getroot()
    desktop = svg.find(".//*[@id='d05-desktop']")
    clean_desktop = clean.find(".//*[@id='d05-desktop']")
    require(desktop is not None and clean_desktop is not None, "缺少翻译前的桌面")
    require(ET.tostring(desktop) == ET.tostring(clean_desktop), "原位翻译改变了底层桌面")
    overlay = svg.find(".//*[@id='d05-overlay']")
    if file.name == "D05-08" + suffix:
        require(overlay is None, "关闭后仍有翻译叠层")
        return
    clip = svg.find(f".//{SVG}clipPath[@id='d05-region']/{SVG}rect")
    require(clip is not None and overlay is not None, "缺少选区或翻译叠层")
    require(overlay.get("clip-path") == "url(#d05-region)", "叠层未裁切在选区内")
    if file.name == "D05-11" + suffix:
        source, bounds = capture_source(entry["captureFile"])
        require(ET.tostring(source).strip() == ET.tostring(desktop).strip(),
                "截图和翻译使用了不同的原桌面")
        require(bounds == [clip.get(k) for k in ("x","y","width","height")], "翻译未使用截图操作条的实际选区")
    if file.name == "D05-03" + suffix:
        selection = ET.parse(file.with_name("D05-01" + suffix)).getroot()
        original = selection.find(f".//{SVG}clipPath[@id='d05-region']/{SVG}rect")
        require(original is not None and original.attrib == clip.attrib, "译文偏离了原选区")


def check_svg(file, entry):
    svg = ET.parse(file).getroot()
    ns = SVG
    require(svg.tag == ns + "svg", "根元素缺少 SVG 命名空间")
    require((svg.get("width"), svg.get("height"), svg.get("viewBox")) ==
            ("1440", "810", "0 0 1440 810"), "规范图画布尺寸不符")
    require(svg.findtext(ns + "title") == entry["title"], "图内标题与所选状态不符")
    require(svg.findtext(ns + "desc") == entry["description"], "图内外观或状态描述不符")
    require(svg.find(".//" + ns + "path") is not None, "缺少规范图内容")
    if file.name.startswith("D05-"):
        check_d05(file, svg, entry)
    elif entry.get("captureFile"):
        check_capture_crop(svg, entry["captureFile"])
    forbidden = {ns + name for name in ("a", "script", "foreignObject", "image")}
    declared_ids = [element.get("id") for element in svg.iter() if element.get("id")]
    ids = set(declared_ids)
    require(len(ids) == len(declared_ids), "画板内 ID 重复，可能引用错误的裁切或背景")
    for element in svg.iter():
        require(element.tag not in forbidden, "画板包含外部内容元素")
        for key, value in element.attrib.items():
            require("http://" not in value and "https://" not in value, "画板引用远程资源")
            if key.rsplit("}", 1)[-1] == "href":
                require(value.startswith("#") and value[1:] in ids, "画板内部引用无效")
            for target in re.findall(r"url\(([^)]+)\)", value):
                require(target.startswith("#") and target[1:] in ids, "画板的裁切或绘制引用无效")


def check_png(file):
    with Image.open(file, formats=["PNG"]) as image:
        width, height = image.size
        require(width >= 1280 and height >= 768, "原稿分辨率不足")
        image.verify()
    # Pillow requires reopening the file after checking its chunks and CRCs.
    with Image.open(file, formats=["PNG"]) as image:
        image.load()


if __name__ == "__main__":
    for entry in json.load(sys.stdin):
        file = Path(entry["file"])
        try:
            if file.suffix == ".svg":
                check_svg(file, entry)
            else:
                check_png(file)
        except (ValueError, OSError, SyntaxError) as error:
            sys.exit(f"{file}: {error}")
