"""Значок, заставка и картинка установщика из логотипа (Tools/AppIcon/AppIcon.svg).
Готовые файлы лежат в репозитории; запускать, только если изменился логотип:
    pip install cairosvg pillow && python3 pictures.py
"""
import io
import re
from pathlib import Path

import cairosvg
from PIL import Image, ImageChops, ImageDraw, ImageFilter

here = Path(__file__).resolve().parent
resources = here.parent / "src/main/resources"
source = (here.parents[2] / "Tools/AppIcon/AppIcon.svg").read_text()
# Сам знак без белого фона; рамка — его края
mark = re.sub(r"<rect[^>]*/>", "", source).replace('viewBox="0 0 1024 1024"', 'viewBox="152 153.4 722 722"')


def sign(size):
    return Image.open(io.BytesIO(cairosvg.svg2png(bytestring=mark.encode(), output_width=size, output_height=size))).convert("RGBA")


def tile(size, share, radius=0.225):
    """Белая плитка со знаком: видна и на светлой, и на тёмной панели задач"""
    big = size * 8
    shape = Image.new("L", (big, big), 0)
    ImageDraw.Draw(shape).rounded_rectangle((0, 0, big - 1, big - 1), big * radius, fill=255)
    shape = shape.resize((size, size), Image.LANCZOS)
    inner = Image.new("L", (big, big), 0)
    edge = max(4, big // 220)
    ImageDraw.Draw(inner).rounded_rectangle((edge, edge, big - 1 - edge, big - 1 - edge), big * radius - edge, fill=255)
    inner = inner.resize((size, size), Image.LANCZOS)
    face = Image.composite(Image.new("RGBA", (size, size), "#FFFFFF"), Image.new("RGBA", (size, size), "#D9DAE0"), inner)
    side = round(size * share)
    face.alpha_composite(sign(side), ((size - side) // 2, (size - side) // 2))
    face.putalpha(ImageChops.multiply(face.getchannel("A"), shape))
    return face


def icon(size):
    # Мелкому значку поля ни к чему: знак крупнее, чтобы читался
    return tile(size, 0.78 if size <= 24 else 0.72 if size <= 48 else 0.64)


sizes = [16, 20, 24, 32, 40, 48, 64, 128, 256]
icons = {size: icon(size) for size in sizes}
icons[256].save(here / "icon.ico", sizes=[(size, size) for size in sizes], append_images=[icons[size] for size in sizes[:-1]])
for size in (16, 24, 32, 48, 64, 128, 256):
    icons[size].save(resources / f"icon-{size}.png", optimize=True)

# Заставка на время запуска: одна плитка с тенью, поэтому подходит к любому фону. Имена с процентами Java находит сама — для экранов с увеличением
for percent in (100, 125, 150, 175, 200, 300):
    def px(value):
        return round(value * percent / 100)
    canvas = Image.new("RGBA", (px(196), px(196)), (0, 0, 0, 0))
    face = tile(px(132), 0.64)
    shadow = Image.new("RGBA", canvas.size, (21, 22, 29, 0))
    place = (px(32), px(28))
    shadow.paste((21, 22, 29, 70), (place[0], place[1] + px(8)), face.getchannel("A"))
    canvas.alpha_composite(shadow.filter(ImageFilter.GaussianBlur(px(10))))
    canvas.alpha_composite(face, place)
    canvas.save(here / ("splash.png" if percent == 100 else f"splash@{percent}pct.png"), optimize=True)

# Левая часть окна установщика; вдвое крупнее нужного — для экранов с увеличением
side = Image.new("RGB", (328, 628), "#F4F4F6")
face = tile(176, 0.64)
side.paste(face, ((328 - 176) // 2, 226), face)
side.save(here / "side.bmp")
