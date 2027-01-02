#!/bin/zsh
# Builds the app's code with app_checks.swift in place of its window and runs it.   tests/app_checks.sh [PROJECT FOLDER]
set -e
H="${0:A:h}"; P="${${1:-$H/..}:A}"; TOOLS="$H/../app/tools"; T=$(mktemp -d); N=DT$RANDOM
trap 'for v in ${N}A ${N}B; do [ -d "/Volumes/$v" ] && hdiutil detach -quiet -force "/Volumes/$v"; done; rm -rf "$T"' EXIT
A="$T/Checks.app/Contents"; mkdir -p "$A/MacOS" "$A/Resources" "$T/src" "$T/home" "$T/state" "$T/music/A" "$T/music/B"
cp "$P"/app/*.swift "$T/src/"; sed -i '' 's/^@main struct DAPtimizerApp/struct DAPtimizerApp/' "$T/src/DAPtimizer.swift"; cp "$H/app_checks.swift" "$T/src/"
SDK=/Library/Developer/CommandLineTools/SDKs/MacOSX26.5.sdk; [ -d "$SDK" ] || SDK=$(xcrun --show-sdk-path)
nice swiftc -sdk "$SDK" -swift-version 5 -parse-as-library -target $(uname -m)-apple-macosx15.0 "$T"/src/*.swift -o "$A/MacOS/Checks"
cp "$P"/*.py "$P/players.json" "$P/usage.json" "$A/Resources/"; for x in "$TOOLS"/*(/) "$TOOLS/ffmpeg"; do ln -s "${x:A}" "$A/Resources/"; done
printf 'import json, sys\nfor t in ["x" * 300000] + [f"\\u00e9\\u2028{i}" for i in range(3000)]:\n    sys.stdout.buffer.write((json.dumps({"type": "progress", "text": t}, ensure_ascii=False) + "\\n").encode())\nsys.stdout.flush()\nsys.exit("it broke")\n' > "$A/Resources/talk.py"
printf 'import sys\nsys.stdin.read()\n' > "$A/Resources/stuck.py"  # says nothing, like a card waiting for macOS to allow it
echo '<?xml version="1.0"?><plist version="1.0"><dict><key>CFBundleIdentifier</key><string>local.daptimizer.checks</string><key>CFBundleExecutable</key><string>Checks</string></dict></plist>' > "$A/Info.plist"
"$TOOLS/python-arm64/bin/python3" - "$T/music" <<'P'
import subprocess, sys, shutil
from pathlib import Path
from mutagen.flac import FLAC
top = Path(sys.argv[1])
subprocess.run([shutil.which("ffmpeg") or "/opt/homebrew/bin/ffmpeg", "-v", "error", "-f", "lavfi", "-i", "sine=duration=1", str(top / "x.flac")], check=True)
for lib, n in (("A", 400), ("B", 2)):
    for i in range(n):
        p = top / lib / f"Album {i // 20}" / f"{i}.flac"
        p.parent.mkdir(parents=True, exist_ok=True)
        shutil.copy(top / "x.flac", p)
        f = FLAC(p); f.update(title=f"{lib} {i}", artist="Band", album=f"Album {i // 20}"); f.save()
P
for v in ${N}A ${N}B; do  # two pretend cards
  hdiutil create -quiet -size 100m -fs ExFAT -volname $v -layout MBRSPUD "$T/$v"; hdiutil attach -quiet -nobrowse "$T/$v.dmg"
done
HOME="$T/home" DAPTIMIZER_TEST_STATE="$T/state" DAPTIMIZER_TEST_CARD=/nowhere "$A/MacOS/Checks" "$T/music" "/Volumes/${N}A" "/Volumes/${N}B"
