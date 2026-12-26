"""Шрифт «CloudBars»: вместо цифр — столбики звуковой волны разной высоты, всё остальное невидимо и без ширины.
Запуск: python make_bars.py <куда положить CloudBars.ttf>"""
import math
import sys

from fontTools.fontBuilder import FontBuilder
from fontTools.pens.ttGlyphPen import TTGlyphPen

EM = 1000
# Высота столбика для каждой цифры, в долях строки. Соседние цифры заметно отличаются: иначе волна «замирает»
HEIGHTS = [0.36, 0.60, 0.84, 0.52, 0.76, 0.44, 0.68, 0.92, 0.30, 1.00]
BAR, STEP = 190, 330


def bar(height):
    """Столбик со скруглёнными концами, по центру строки"""
    pen = TTGlyphPen(None)
    radius = BAR / 2
    left, right = (STEP - BAR) / 2, (STEP + BAR) / 2
    bottom, top = (EM - height * EM) / 2, (EM + height * EM) / 2
    k = radius * math.tan(math.pi / 8)
    points = []
    middle = (left + right) / 2
    # Четверть круга — две кривые второго порядка
    d = radius * math.sqrt(0.5)
    pen.moveTo((left, bottom + radius))
    pen.lineTo((left, top - radius))
    pen.qCurveTo((left, top - radius + k), (middle - d, top - radius + d))
    pen.qCurveTo((middle - k, top), (middle, top))
    pen.qCurveTo((middle + k, top), (middle + d, top - radius + d))
    pen.qCurveTo((right, top - radius + k), (right, top - radius))
    pen.lineTo((right, bottom + radius))
    pen.qCurveTo((right, bottom + radius - k), (middle + d, bottom + radius - d))
    pen.qCurveTo((middle + k, bottom), (middle, bottom))
    pen.qCurveTo((middle - k, bottom), (middle - d, bottom + radius - d))
    pen.qCurveTo((left, bottom + radius - k), (left, bottom + radius))
    pen.closePath()
    return pen.glyph()


def main(path):
    digits = ["zero", "one", "two", "three", "four", "five", "six", "seven", "eight", "nine"]
    names = [".notdef", "blank"] + digits
    glyphs = {".notdef": TTGlyphPen(None).glyph(), "blank": TTGlyphPen(None).glyph()}
    widths = {".notdef": 0, "blank": 0}
    for name, height in zip(digits, HEIGHTS):
        glyphs[name] = bar(height)
        widths[name] = STEP
    cmap = {ord(str(number)): name for number, name in enumerate(digits)}
    for character in " :.,-−\u00a0\u202f\u2009\u200e\u200f":
        cmap[ord(character)] = "blank"

    font = FontBuilder(EM, isTTF=True)
    font.setupGlyphOrder(names)
    font.setupCharacterMap(cmap)
    font.setupGlyf(glyphs)
    table = font.font["glyf"]
    font.setupHorizontalMetrics({name: (widths[name], getattr(table[name], "xMin", 0) or 0) for name in names})
    font.setupHorizontalHeader(ascent=EM, descent=0)
    font.setupNameTable({
        "familyName": "CloudBars", "styleName": "Regular", "uniqueFontIdentifier": "CloudBars-Regular",
        "fullName": "CloudBars", "psName": "CloudBars", "version": "Version 1.000",
    })
    font.setupOS2(sTypoAscender=EM, sTypoDescender=0, sTypoLineGap=0, usWinAscent=EM, usWinDescent=0, sxHeight=EM // 2, sCapHeight=EM)
    font.setupPost(isFixedPitch=1)
    font.save(path)


main(sys.argv[1])
