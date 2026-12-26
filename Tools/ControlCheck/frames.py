#!/usr/bin/env python3
"""Кадры подряд, пока проверка просит: по одному снимку анимаций не видно.

frames.py <симулятор> <папка снимков> — проверка (`ControlCheck.film`) кладёт в папку файл film.txt с названием съёмки.
Пока он там, снимаем экран раз за разом, а потом складываем кадры в один снимок `film-<название>.png`.
Останавливает файл done.txt. Нужен Pillow.
"""
import os
import pathlib
import subprocess
import sys
import tempfile
import time

from PIL import Image, ImageDraw

# Съёмка по началу названия: какая доля экрана нужна (сверху), сколько кадров в ряд и сколько всего
LOOKS = {"island": (0.3, 3, 15), "widget": (0.6, 4, 12), "cold": (0.6, 4, 12), "again": (0.6, 4, 12), "lock": (1, 5, 10)}
WIDTH = 1400


def sheet(frames: list, name: str, folder: pathlib.Path) -> None:
    """Внизу каждого кадра — секунда съёмки"""
    share, columns, count = LOOKS[name.split("-")[0]]
    step = max(len(frames) / count, 1)
    picked = [frames[int(i * step)] for i in range(min(len(frames), count))]
    width = WIDTH // columns - 8
    tiles = []
    for moment, path in picked:
        image = Image.open(path).convert("RGB")
        image = image.crop((0, 0, image.width, int(image.height * share)))
        image = image.resize((width, int(image.height * width / image.width)))
        ImageDraw.Draw(image).text((8, image.height - 18), f"{moment:.1f}", fill=(255, 0, 90))
        tiles.append(image)
    height = tiles[0].height
    rows = (len(tiles) + columns - 1) // columns
    whole = Image.new("RGB", ((width + 8) * columns, (height + 8) * rows), (120, 120, 120))
    for i, tile in enumerate(tiles):
        whole.paste(tile, (i % columns * (width + 8), i // columns * (height + 8)))
    whole.save(folder / f"film-{name}.png")


def main() -> None:
    device, folder = sys.argv[1], pathlib.Path(sys.argv[2])
    mark, done = folder / "film.txt", folder / "done.txt"
    store = pathlib.Path(tempfile.mkdtemp())
    films: dict = {}
    while not done.exists():
        try:
            name = mark.read_text(encoding="utf-8").strip()
        except FileNotFoundError:
            time.sleep(0.05)
            continue
        film = films.setdefault(name, {"since": time.time(), "frames": [], "load": os.getloadavg()[0]})
        moment = time.time() - film["since"]
        path = store / f"{name}-{len(film['frames']):03}.jpg"
        subprocess.run(["xcrun", "simctl", "io", device, "screenshot", "--type=jpeg", str(path)], capture_output=True)
        if path.exists():
            film["frames"].append((moment, path))
    for name, film in films.items():
        # Очередь к процессору больше числа ядер — симулятор не успевает рисовать, и пустой снимок ещё не ошибка
        print(f"{name}: кадров {len(film['frames'])}, очередь к процессору {film['load']:.0f} на {os.cpu_count()} ядра")
        if film["frames"]:
            sheet(film["frames"], name, folder)


if __name__ == "__main__":
    main()
