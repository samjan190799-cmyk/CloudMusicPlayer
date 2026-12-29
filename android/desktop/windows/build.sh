#!/bin/bash
# Собирает установщик CloudPlayer для Windows на Linux (Ubuntu 24.04).
#   sudo apt-get install -y nsis gcc-mingw-w64-x86-64
#   android/desktop/windows/build.sh
# Готовый файл: android/desktop/build/CloudPlayer-<версия>-Setup.exe. Одинаковый код даёт одинаковый до байта файл:
# так видно, что GitHub проверил на Windows ровно то, что отправлено
set -euo pipefail
export LC_ALL=C.UTF-8 TZ=UTC
here=$(cd "$(dirname "$0")" && pwd)
desktop=$(dirname "$here")
version=$(sed -n 's/^version = "\(.*\)"$/\1/p' "$desktop/build.gradle.kts")
work=$desktop/build/windows
stage=$work/stage
java=${JAVA_CACHE:-$HOME/.cache/cloudplayer-java}

# Java от Eclipse Temurin: для Windows — её и кладём внутрь, для Linux — нужна только, чтобы из первой собрать меньшую
release=https://github.com/adoptium/temurin21-binaries/releases/download/jdk-21.0.13.1%2B2
get() { # файл, контрольная сумма
    [ -d "$java/$1.d" ] && return
    mkdir -p "$java"
    curl -fsSL --retry 3 -o "$java/$1" "$release/$1"
    echo "$2  $java/$1" | sha256sum -c --quiet
    mkdir "$java/$1.tmp"
    case $1 in
        *.zip) unzip -q "$java/$1" -d "$java/$1.tmp" ;;
        *) tar -xzf "$java/$1" -C "$java/$1.tmp" ;;
    esac
    mv "$java/$1.tmp" "$java/$1.d"
    rm "$java/$1"
}
get OpenJDK21U-jdk_x64_windows_hotspot_21.0.13.1_2.zip bbebea1469996b276683c9299c227b294f85c847039c82633218186a4ad4fbf2
get OpenJDK21U-jdk_x64_linux_hotspot_21.0.13.1_2.tar.gz bb8a93f9ae6e7a693b2b721e85dbeff26ae1a77447985a8d7afcdd9c7cf6222e
windows=$(echo "$java"/*windows*.d/*)
linux=$(echo "$java"/*linux*.d/*)

echo "Программа $version"
# Классы — с нуля: досборка изменённого даёт чуть другие файлы
(cd "$desktop/.." && ./gradlew --console=plain -q --no-build-cache :core:cleanCompileKotlin :desktop:cleanCompileKotlin :desktop:program)
rm -rf "$work"
mkdir -p "$stage"
cp -r "$desktop/build/program/." "$stage"
cp "$here"/splash*.png "$stage/app"
# Лицензия libmpg123-0.dll просит, чтобы её текст лежал рядом
cp /usr/share/common-licenses/LGPL-2.1 "$stage/native/libmpg123-LGPL-2.1.txt"

echo "Java"
"$linux/bin/jlink" --module-path "$windows/jmods" --output "$stage/runtime" --strip-java-debug-attributes --no-header-files --no-man-pages \
    --add-modules java.base,java.desktop,java.logging,java.management,java.naming,java.net.http,java.sql,jdk.crypto.ec,jdk.crypto.mscapi,jdk.management,jdk.unsupported
# Запускает её CloudPlayer.exe, а собирать что-либо с ней никто не будет
rm "$stage"/runtime/bin/{java,javaw,keytool}.exe "$stage"/runtime/lib/*.lib "$stage"/runtime/lib/jrt-fs.jar

echo "CloudPlayer.exe и helper.dll"
gcc="x86_64-w64-mingw32-gcc -O2 -Wall -Wextra -Werror -DUNICODE -D_UNICODE -D_WIN32_WINNT=0x0A00 -DNTDDI_VERSION=0x0A000006 -I$windows/include -I$windows/include/win32 -static -s -Wl,--no-insert-timestamp"
cd "$here"
x86_64-w64-mingw32-windres -c 65001 "-DNUMBERS=${version//./,},0" "-DVERSION=\\\"$version\\\"" launcher.rc -O coff -o "$work/launcher.res"
$gcc -municode -mwindows launcher.c "$work/launcher.res" -o "$stage/CloudPlayer.exe" -lole32 -luuid -lshell32
# Иначе место в памяти компоновщик выбирает по имени папки, и файл у каждого свой
$gcc -shared -Wl,--disable-auto-image-base helper.c sound.c -o "$stage/native/helper.dll" -lruntimeobject -lshcore -lshlwapi -ldwmapi -lcrypt32 -lole32 -luuid -ladvapi32 -lmmdevapi -lwinhttp

echo "Установщик"
find "$stage" -exec chmod u+rw {} + -exec touch -h -d "$(date -u -d "$(sed -n 's/^val day = LocalDate.of(\([0-9]*\), \([0-9]*\), \([0-9]*\)).*/\1-\2-\3/p' "$desktop/build.gradle.kts")" +%F)" {} +
out=$desktop/build/CloudPlayer-$version-Setup.exe
makensis -V2 -INPUTCHARSET UTF8 "-DVERSION=$version" "-DSTAGE=$stage" "-DOUT=$out" installer.nsi
du -sh "$stage" "$out"
sha256sum "$out"
