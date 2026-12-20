"""Rebuild color ligatures with python3 build_font.py /path/to/wechat-emoji (requires fonttools)."""

import json
import re
import struct
import sys
from pathlib import Path

from fontTools.feaLib.builder import addOpenTypeFeaturesFromString
from fontTools.fontBuilder import FontBuilder
from fontTools.pens.ttGlyphPen import TTGlyphPen
from fontTools.ttLib import newTable
from fontTools.ttLib.tables.sbixGlyph import Glyph
from fontTools.ttLib.tables.sbixStrike import Strike


HERE = Path(__file__).resolve().parent
ASSETS = HERE.parents[1] / "Images.xcassets" / "Chat"


def read_icons(root):
    icons = {}
    for source in ("web.wechat.com", "mp.weixin.qq.com", "emojipedia.org"):
        for path in sorted((root / source / "uncompressed").glob("*.png")):
            code = "[" + path.stem.split("_")[-1] + "]"
            data = path.read_bytes()
            width, height = struct.unpack_from(">II", data, 16)
            if code not in icons or width > icons[code][0]:
                icons[code] = (width, height, data)
    return icons


def build_font(family, size, group):
    # An sbix strike has a single pixel scale. Separate the smaller originals
    # so both sizes occupy 1.2 em without resampling any of the source PNGs.
    font = FontBuilder(1000, isTTF=True)
    cmap = {ord(c): "uni%04X" % ord(c) for c in sorted(set("".join(group)))}
    order = [".notdef"] + list(cmap.values()) + [f"wx{i}" for i in range(len(group))]
    font.setupGlyphOrder(order)
    font.setupCharacterMap(cmap)
    font.setupGlyf({name: TTGlyphPen(None).glyph() for name in order})
    font.setupHorizontalMetrics({name: (1200, 0) for name in order})
    font.setupHorizontalHeader(ascent=970, descent=-230)
    font.setupNameTable(dict(
        familyName=family, styleName="Regular", uniqueFontIdentifier=family + "-Regular",
        fullName=family + " Regular", psName=family + "-Regular",
    ))
    font.setupOS2(sTypoAscender=970, sTypoDescender=-230, usWinAscent=970, usWinDescent=230)
    font.setupPost()

    sbix = newTable("sbix")
    strike = Strike(ppem=round(size / 1.2), resolution=72)
    substitutions = []
    for i, (code, data) in enumerate(group.items()):
        name = f"wx{i}"
        strike.glyphs[name] = Glyph(
            glyphName=name, originOffsetX=0, originOffsetY=-round(size * 0.19),
            graphicType="png ", imageData=data,
        )
        sequence = " ".join(cmap[ord(c)] for c in code)
        substitutions.append(f"sub {sequence} by {name};")
    sbix.strikes[strike.ppem] = strike
    font.font["sbix"] = sbix
    addOpenTypeFeaturesFromString(
        font.font,
        "languagesystem DFLT dflt; languagesystem hani dflt; languagesystem latn dflt; "
        "feature rlig { " + " ".join(substitutions) + " } rlig;",
    )
    font.font.recalcTimestamp = False
    font.font["head"].created = font.font["head"].modified = 3800000000

    folder = ASSETS / (family + ".dataset")
    folder.mkdir(exist_ok=True)
    metadata = {
        "info": {"version": 1, "author": "xcode"},
        "data": [{"idiom": "universal", "filename": "Expressions.ttf"}],
    }
    (folder / "Contents.json").write_text(json.dumps(metadata, indent=2) + "\n")
    font.save(folder / "Expressions.ttf")


if __name__ == "__main__":
    icons = read_icons(Path(sys.argv[1]))
    swift = (HERE / "WxExpressions.swift").read_text()
    codes = re.findall(r'"(\[.+?\])"', swift.split("private static let regular")[0])
    if list(icons) != codes:
        sys.exit("The artwork differs from the WxExpressions.codes catalog.")
    for size, family in [(128, "TelegramZWx"), (64, "TelegramZWxExtra")]:
        group = {k: data for k, (w, h, data) in icons.items() if w == h == size}
        if len(group) != (109 if size == 128 else 2):
            sys.exit(f"Unexpected artwork dimensions for {family}")
        build_font(family, size, group)
