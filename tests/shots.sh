#!/bin/zsh
# Draws every theme to PICTURES and tests Music location.   tests/shots.sh FOLDER-WITH-SOME-ALBUMS PICTURES
set -e
H="${0:A:h}"; P="$H/.."; TOOLS="$P/app/tools"; IN="${1:A}"; mkdir -p "$2"; OUT="${2:A}"; T=$(mktemp -d); T="${T:A}"; trap 'rm -rf "$T"' EXIT
A="$T/Shots.app/Contents"; mkdir -p "$A/MacOS" "$A/Resources" "$T/src" "$T/home/Music" "$T/home/Downloads" "$T/state" "$T/home/Library music"
cp "$P"/app/*.swift "$H/shots.swift" "$T/src/"; sed -i '' 's/^@main struct DAPtimizerApp/struct DAPtimizerApp/' "$T/src/DAPtimizer.swift"
SDK=/Library/Developer/CommandLineTools/SDKs/MacOSX26.5.sdk; [ -d "$SDK" ] || SDK=$(xcrun --show-sdk-path)
nice swiftc -sdk "$SDK" -swift-version 5 -parse-as-library -target $(uname -m)-apple-macosx15.0 "$T"/src/*.swift -o "$A/MacOS/Shots"
cp "$P"/*.py "$P/players.json" "$A/Resources/"; for x in "$TOOLS"/*(/) "$TOOLS/ffmpeg"; do ln -s "${x:A}" "$A/Resources/"; done
echo '<?xml version="1.0"?><plist version="1.0"><dict><key>CFBundleIdentifier</key><string>local.daptimizer.shots</string><key>CFBundleExecutable</key><string>Shots</string></dict></plist>' > "$A/Info.plist"
cp -cR "$IN"/. "$T/home/Library music/"; cp -cR "$IN" "$T/home/Music/mine"; cp -cR "$IN" "$T/home/Downloads/old copy"
HOME="$T/home" DAPTIMIZER_TEST_STATE="$T/state" DAPTIMIZER_TEST_CARD=/nowhere "$A/MacOS/Shots" "$T/home" "$OUT"
