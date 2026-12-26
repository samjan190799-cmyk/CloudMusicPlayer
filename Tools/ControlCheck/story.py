"""story.py <симулятор> <приложение.app> — что делало приложение, пока его не было на экране.

Процесс, запущенный кнопкой, никто не видит. О нём рассказывают три источника: журнал самого приложения (в симуляторе
`AppLog` пишет его ещё и в файл), отчёты о сбоях и строки iOS — когда она его запускала, усыпляла и закрывала и что
отвечала на обновления карточки. Время в начале строк — то же, что в первой строке `controls.txt`.
"""
import json
import pathlib
import plistlib
import re
import subprocess
import sys
import time

LONG = 260


def run(*command, seconds=60):
    try:
        done = subprocess.run(command, stdout=subprocess.PIPE, stderr=subprocess.DEVNULL, timeout=seconds)
        return done.stdout.decode(errors="replace")
    except subprocess.TimeoutExpired as late:
        say(f"{command[2] if len(command) > 2 else command[0]}: не дождались за {seconds} с, показываем, что успели")
        return (late.stdout or b"").decode(errors="replace")


def say(text):
    print("STORY " + text[:LONG], flush=True)


def show(title, lines, limit):
    say(f"--- {title}: строк {len(lines)}" + (f", последние {limit}" if len(lines) > limit else ""))
    for line in lines[-limit:]:
        say(line)


def journal(device, bundle):
    folder = pathlib.Path(run("xcrun", "simctl", "get_app_container", device, bundle, "data").strip())
    log = folder / "Documents/app.log"
    show("журнал приложения", log.read_text(encoding="utf-8", errors="replace").splitlines() if log.exists() else [], 400)


def crashes():
    reports = pathlib.Path.home() / "Library/Logs/DiagnosticReports"
    fresh = [f for f in reports.glob("*.ips") if time.time() - f.stat().st_mtime < 3600]
    say(f"--- сбои: {len(fresh)}")
    for file in sorted(fresh, key=lambda f: f.stat().st_mtime)[-6:]:
        say(file.name)
        try:
            body = json.loads(file.read_text(encoding="utf-8", errors="replace").split("\n", 1)[1])
        except (IndexError, ValueError):
            continue
        for key in ("captureTime", "exception", "termination", "asi"):
            if key in body:
                say(f"  {key}: {json.dumps(body[key], ensure_ascii=False)}")
        images, threads = body.get("usedImages", []), body.get("threads", [])
        for frame in (threads[body.get("faultingThread", 0)].get("frames", []) if threads else [])[:14]:
            image = images[frame["imageIndex"]].get("name", "?") if frame.get("imageIndex", len(images)) < len(images) else "?"
            say(f"  {image}  {frame.get('symbol', frame.get('imageOffset'))}")


def system(device, bundle):
    life = " OR ".join(f'eventMessage CONTAINS "{word}"' for word in ("uspending", "esuming", "erminat", "exited", "aunch"))
    predicate = (
        f'(process == "runningboardd" AND eventMessage CONTAINS "{bundle}" AND ({life}))'
        f' OR process == "liveactivitiesd" OR (process == "chronod" AND eventMessage CONTAINS "{bundle}")'
    )
    lines = run("xcrun", "simctl", "spawn", device, "log", "show", "--last", "16m", "--style", "compact",
                "--predicate", predicate, seconds=150).splitlines()
    trouble = re.compile(r"error|fail|budget|throttl|timed? ?out|denied|reject", re.I)
    show("iOS о приложении", [line for line in lines if " runningboardd[" in line], 120)
    show("iOS о карточке", [line for line in lines if " liveactivitiesd[" in line and (bundle in line or trouble.search(line))], 160)
    show("iOS о виджете: что не вышло", [line for line in lines if " chronod[" in line and trouble.search(line)], 60)


def main():
    device, app = sys.argv[1], pathlib.Path(sys.argv[2])
    bundle = plistlib.loads((app / "Info.plist").read_bytes())["CFBundleIdentifier"]
    for part in (lambda: journal(device, bundle), crashes, lambda: system(device, bundle)):
        try:
            part()
        except Exception as error:  # рассказ неполный — всё равно лучше, чем никакого
            say(f"не вышло: {type(error).__name__}: {error}")


if __name__ == "__main__":
    main()
