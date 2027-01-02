#!/bin/zsh
# Builds "DAPtimizer.app" next to this folder.
set -e
cd "$(dirname "$0")"; T=$(mktemp -d); A="$T/DAPtimizer.app"; mkdir -p "$A/Contents/MacOS" "$A/Contents/Resources" "$T/i.iconset"
SDK=/Library/Developer/CommandLineTools/SDKs/MacOSX26.5.sdk  # the 27 kit needs full Xcode
[ -d "$SDK" ] || SDK=$(xcrun --show-sdk-path)
[ -x tools/ffmpeg ] || ./get_tools.sh
for a in arm64 x86_64; do swiftc -sdk "$SDK" -O -wmo -swift-version 5 -parse-as-library -target $a-apple-macosx15.0 DAPtimizer.swift Playlists.swift PlaylistPicker.swift Sync.swift Tags.swift Edit.swift Move.swift Tour.swift Add.swift Theme.swift Gather.swift Optimize.swift Profiles.swift Sidebar.swift Artist.swift Flash.swift Genres.swift Usage.swift -o "$T/$a" & done; wait
lipo -create "$T/arm64" "$T/x86_64" -output "$A/Contents/MacOS/DAPtimizer"
uv run -q icon.py "$T/i.png"
for s in 16 32 128 256 512; do sips -z $s $s "$T/i.png" --out "$T/i.iconset/icon_${s}x$s.png" >/dev/null; sips -z $((s*2)) $((s*2)) "$T/i.png" --out "$T/i.iconset/icon_${s}x$s@2x.png" >/dev/null; done
iconutil -c icns "$T/i.iconset" -o "$A/Contents/Resources/icon.icns"
cp ../daptimizer.py ../host.py ../playlists.py ../sync.py ../fit.py ../organize.py ../firmware.py ../genres.py ../usage.py ../usage.json ../players.json "Third-party software.txt" "$A/Contents/Resources/"; cp -R tools/ "$A/Contents/Resources/"
cat > "$A/Contents/Info.plist" <<P
<?xml version="1.0" encoding="UTF-8"?><!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict><key>CFBundleName</key><string>DAPtimizer</string><key>CFBundleExecutable</key><string>DAPtimizer</string>
<key>CFBundleIdentifier</key><string>local.daptimizer</string><key>CFBundlePackageType</key><string>APPL</string><key>CFBundleIconFile</key><string>icon</string>
<key>CFBundleShortVersionString</key><string>1.0 RC 1.3.3</string><key>CFBundleVersion</key><string>1</string><key>LSMinimumSystemVersion</key><string>15.0</string><key>NSHighResolutionCapable</key><true/></dict></plist>
P
codesign --force -s - "$A"; codesign --verify --strict "$A"
rm -rf "../DAPtimizer.app"; mv "$A" ..; rm -r "$T"; echo built
