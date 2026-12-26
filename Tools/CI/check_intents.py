#!/usr/bin/env python3
"""Видит ли iOS быстрые кнопки: читает описание команд, которое сборка кладёт в приложение и в виджет.

check_intents.py <путь к .app> — команды из Sources/Widget/QuickButtonIntents.swift должны быть описаны в обоих
(без описания в приложении кнопка не откроет его, без описания в виджете её не будет в Пункте управления),
а готовые команды из CloudPlayerShortcuts.swift — в приложении.
"""
import json
import pathlib
import re
import sys

ROOT = pathlib.Path(__file__).resolve().parents[2]


def described(bundle: pathlib.Path) -> dict:
    files = list(bundle.glob("Metadata.appintents/*.actionsdata"))
    return json.loads(files[0].read_text(encoding="utf-8")) if files else {}


def main() -> int:
    app = pathlib.Path(sys.argv[1])
    source = (ROOT / "Sources/Widget/QuickButtonIntents.swift").read_text(encoding="utf-8")
    intents = re.findall(r"^struct (\w+): \w*Intent\b", source, re.M)
    shortcuts = (ROOT / "Sources/Services/CloudPlayerShortcuts.swift").read_text(encoding="utf-8").count("AppShortcut(")
    problems = [] if intents else ["в исходниках не нашлось ни одной команды"]

    for bundle in [app, *app.glob("PlugIns/*.appex")]:
        data = described(bundle)
        actions = data.get("actions", {})
        if not actions:
            print(f"{bundle.name}: в описании есть только {sorted(data)}")
        missing = [name for name in intents if name not in actions]
        print(f"{bundle.name}: команд {len(actions)}, готовых команд {len(data.get('autoShortcuts', []))}")
        for name in intents:
            about = actions.get(name, {})
            shown = {key: about[key] for key in ("openAppWhenRun", "supportedModes", "systemProtocols", "isDiscoverable") if key in about}
            print(f"  {name}: {json.dumps(shown, ensure_ascii=False)}")
        if missing:
            problems.append(f"{bundle.name}: нет описания {', '.join(missing)}")
    if len(described(app).get("autoShortcuts", [])) != shortcuts:
        problems.append(f"{app.name}: готовых команд должно быть {shortcuts}")

    for problem in problems:
        print(f"::error::{problem}")
    return 1 if problems else 0


if __name__ == "__main__":
    sys.exit(main())
