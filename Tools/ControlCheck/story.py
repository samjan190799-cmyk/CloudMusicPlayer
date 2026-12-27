"""story.py <симулятор> <приложение.app> <controls.txt> — что делало приложение, пока его не было на экране.

Процесс, запущенный кнопкой, никто не видит. О нём рассказывают три источника: журнал самого приложения (в симуляторе
`AppLog` пишет его ещё и в файл), отчёты о сбоях и строки iOS — когда она его запускала, усыпляла и закрывала, что
отвечала на обновления карточки и что делала с нажатием Shazam, пока не отдала его приложению. Время в начале строк —
то же, что в первой строке `controls.txt`.
"""
import datetime
import json
import pathlib
import plistlib
import re
import subprocess
import sys
import time

LONG = 260
# Кто в iOS передаёт нажатие приложению — и что в его записях к делу не относится
PRESS = " OR ".join((
    'subsystem CONTAINS "com.apple.link"', 'subsystem CONTAINS[c] "appintents"', 'process == "linkd"',
    'eventMessage CONTAINS "RecognizeSongIntent"', 'eventMessage CONTAINS "AudioRecording"',
    '(process == "CloudMusicPlayer" AND (subsystem CONTAINS[c] "audio" OR subsystem CONTAINS[c] "activity"))',
))
NOISE = re.compile(r"BoardServices:XPCErrors| duetexpertd\[| spotlight|<compose failure|rename power assertion")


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
    lines = log.read_text(encoding="utf-8", errors="replace").splitlines() if log.exists() else []
    # YouTube машинам GitHub песен не отдаёт — это и так известно
    show("журнал приложения", [line for line in lines if "YouTubeService" not in line], 400)
    return lines


def presses(told, lines):
    """Когда проверка нажимала Shazam и когда приложение начинало слушать: между ними нажатие было у iOS"""
    began = re.search(r"начало в (\d\d:\d\d:\d\d)", told)
    if not began:
        return
    now = datetime.datetime.now()

    def moment(clock):
        found = datetime.datetime.combine(now.date(), datetime.time.fromisoformat(clock))
        return found if found <= now else found - datetime.timedelta(days=1)

    for line in told.splitlines():
        second = re.match(r"CONTROL\s+([\d.]+)", line)
        if second and "нажат" in line and ("Узнать песню" in line or "Ещё раз" in line):
            at = moment(began[1]) + datetime.timedelta(seconds=float(second[1]))
            yield at, "нажали", -4, 5
    for line in lines:
        if "Shazam: слушает в фоне" in line:
            yield moment(re.search(r"\d\d:\d\d:\d\d", line)[0]), "начал слушать", -3, 2


def handing(device, told, lines):
    """Что iOS делала с нажатием, пока не отдала его приложению"""
    stamp = "%Y-%m-%d %H:%M:%S"
    for at, what, before, after in sorted(presses(told, lines))[:12]:
        begin, end = (at + datetime.timedelta(seconds=shift) for shift in (before, after))
        found = run("xcrun", "simctl", "spawn", device, "log", "show", "--info", "--style", "compact",
                    "--start", begin.strftime(stamp), "--end", end.strftime(stamp), "--predicate", PRESS, seconds=30).splitlines()
        show(f"iOS о нажатии: {what} в {at:%H:%M:%S}", [line for line in found if line[:2] == "20" and not NOISE.search(line)], 220)


def crashes(name):
    reports = pathlib.Path.home() / "Library/Logs/DiagnosticReports"
    fresh = [f for f in reports.glob("*.ips") if time.time() - f.stat().st_mtime < 3600]
    ours = [f for f in fresh if f.name.startswith(name)]
    # Служебные программы самого симулятора падают и без нас
    others = sorted({f.name.split("-20")[0] for f in fresh if f not in ours})
    say(f"--- сбои: {len(ours)}, у других программ {len(fresh) - len(ours)}: {', '.join(others) or 'нет'}")
    for file in sorted(ours, key=lambda f: f.stat().st_mtime)[-6:]:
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
    lines = run("xcrun", "simctl", "spawn", device, "log", "show", "--last", "18m", "--style", "compact",
                "--predicate", predicate, seconds=150).splitlines()
    trouble = re.compile(r"error|fail|budget|throttl|timed? ?out|denied|reject", re.I)
    show("iOS о приложении", [line for line in lines if " runningboardd[" in line and f"<{bundle}.widget" not in line], 120)
    show("iOS о карточке", [line for line in lines if " liveactivitiesd[" in line and (bundle in line or trouble.search(line))], 160)
    show("iOS о виджете: что не вышло", [line for line in lines if " chronod[" in line and trouble.search(line)], 60)


def main():
    device, app, told = sys.argv[1], pathlib.Path(sys.argv[2]), pathlib.Path(sys.argv[3])
    bundle = plistlib.loads((app / "Info.plist").read_bytes())["CFBundleIdentifier"]
    lines = []
    for part in (
        lambda: lines.extend(journal(device, bundle)),
        lambda: crashes(app.stem),
        lambda: handing(device, told.read_text(encoding="utf-8"), lines),
        lambda: system(device, bundle),
    ):
        try:
            part()
        except Exception as error:  # рассказ неполный — всё равно лучше, чем никакого
            say(f"не вышло: {type(error).__name__}: {error}")


if __name__ == "__main__":
    main()
