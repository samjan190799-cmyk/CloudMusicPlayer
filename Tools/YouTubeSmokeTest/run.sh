#!/usr/bin/env bash
# Запуск смоук-теста YouTube на macOS: ./Tools/YouTubeSmokeTest/run.sh
set -euo pipefail
cd "$(dirname "$0")"
ROOT="$(cd ../.. && pwd)"
SHARED="Sources/YouTubeSmokeTest/Shared"
mkdir -p "$SHARED"
cp "$ROOT/Sources/Services/YouTubeService.swift" "$SHARED/"
cp "$ROOT/Sources/Services/YouTubeLinks.swift" "$SHARED/"
cp "$ROOT/Sources/Services/AudioFileSniffer.swift" "$SHARED/"
cp "$ROOT/Sources/Services/RangedDownloader.swift" "$SHARED/"
cp "$ROOT/Sources/Services/StreamProxy.swift" "$SHARED/"
cp "$ROOT/Sources/Services/YouTubeMusic.swift" "$SHARED/"
cp "$ROOT/Sources/Services/YouTubeChannels.swift" "$SHARED/"
cp "$ROOT/Sources/Services/PastedLink.swift" "$SHARED/"
cp "$ROOT/Sources/Services/AudioLevelMeter.swift" "$SHARED/"
cp "$ROOT/Sources/Services/Equalizer.swift" "$SHARED/"
cp "$ROOT/Sources/Services/NameMatching.swift" "$SHARED/"
swift run -c release YouTubeSmokeTest "$@"
