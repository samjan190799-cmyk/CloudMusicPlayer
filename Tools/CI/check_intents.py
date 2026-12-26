#!/usr/bin/env python3
"""Видит ли iOS быстрые кнопки: читает описание команд, которое сборка кладёт в приложение и в виджет.

check_intents.py <путь к .app> — команды из Sources/Widget/QuickButtonIntents.swift должны быть описаны в обоих
(без описания в приложении кнопка не откроет его, без описания в виджете её не будет в Пункте управления),
а готовые команды из CloudPlayerShortcuts.swift — в приложении. Ещё в описании должен стоять каждый вид команды:
по нему iOS решает, где её выполнить, можно ли ей показать карточку и включить микрофон.
"""
import json
import pathlib
import re
import sys

ROOT = pathlib.Path(__file__).resolve().parents[2]

# Как вид команды из кода называется в описании
KINDS = {
    "AudioPlaybackIntent": "com.apple.link.systemProtocol.AudioStarting",
    "AudioRecordingIntent": "com.apple.link.systemProtocol.AudioRecording",
    "LiveActivityIntent": "com.apple.link.systemProtocol.SessionStarting",
}


def described(bundle: pathlib.Path) -> dict:
    files = list(bundle.glob("Metadata.appintents/*.actionsdata"))
    return json.loads(files[0].read_text(encoding="utf-8")) if files else {}


def main() -> int:
    app = pathlib.Path(sys.argv[1])
    source = (ROOT / "Sources/Widget/QuickButtonIntents.swift").read_text(encoding="utf-8")
    # У команды может быть несколько видов, и часть из них — в отдельном extension
    intents: dict = {}
    for name, kinds in re.findall(r"^(?:struct|extension) (\w+): ([\w, ]*Intent)\b", source, re.M):
        intents.setdefault(name, []).extend(KINDS[kind] for kind in kinds.split(", ") if kind in KINDS)
    shortcuts = (ROOT / "Sources/Services/CloudPlayerShortcuts.swift").read_text(encoding="utf-8").count("AppShortcut(")
    problems = [] if intents else ["в исходниках не нашлось ни одной команды"]

    for bundle in [app, *app.glob("PlugIns/*.appex")]:
        data = described(bundle)
        actions = data.get("actions", {})
        if not actions:
            print(f"{bundle.name}: в описании есть только {sorted(data)}")
        missing = [name for name in intents if name not in actions]
        print(f"{bundle.name}: команд {len(actions)}, готовых команд {len(data.get('autoShortcuts', []))}")
        for name, kinds in intents.items():
            about = actions.get(name, {})
            shown = {key: about[key] for key in ("openAppWhenRun", "supportedModes", "systemProtocols", "isDiscoverable") if key in about}
            print(f"  {name}: {json.dumps(shown, ensure_ascii=False)}")
            lost = [kind for kind in kinds if about and kind not in about.get("systemProtocols", [])]
            if lost:
                problems.append(f"{bundle.name}: у {name} в описании нет {', '.join(lost)}")
        if missing:
            problems.append(f"{bundle.name}: нет описания {', '.join(missing)}")
    if len(described(app).get("autoShortcuts", [])) != shortcuts:
        problems.append(f"{app.name}: готовых команд должно быть {shortcuts}")

    for problem in problems:
        print(f"::error::{problem}")
    return 1 if problems else 0


if __name__ == "__main__":
    sys.exit(main())
