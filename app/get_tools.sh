#!/bin/zsh
# Makes app/tools: a small ffmpeg and a private Python for Apple and Intel Macs.
# Only needed once, or to update them. ffmpeg's source comes through Homebrew, which checks its checksum.
set -e; setopt null_glob
cd "$(dirname "$0")"; HERE="$PWD"; OUT="$HERE/tools"; W=$(mktemp -d); mkdir -p "$OUT"
export HOMEBREW_NO_AUTO_UPDATE=1
SDK=/Library/Developer/CommandLineTools/SDKs/MacOSX26.5.sdk; [ -d "$SDK" ] || SDK=$(xcrun --show-sdk-path)

ffmpeg_for() {  # $1 = arm64 or x86_64
  mkdir -p "$W/$1"; cd "$W/$1"
  local extra=(); [ "$1" = x86_64 ] && extra=(--enable-cross-compile --disable-x86asm)
  "$W/src/configure" --arch=$1 --target-os=darwin --cc="clang -arch $1" --extra-cflags="-mmacosx-version-min=14.0 -isysroot $SDK" \
    --extra-ldflags="-mmacosx-version-min=14.0 -isysroot $SDK" $extra --disable-everything --disable-autodetect --disable-doc --disable-debug \
    --disable-network --disable-ffplay --disable-ffprobe --enable-protocol=file,pipe \
    --enable-demuxer=flac,mp3,mov,wav,w64,aiff,ogg,ape,dsf,iff,asf \
    --enable-parser=flac,mpegaudio,aac,opus,vorbis \
    --enable-decoder='flac,mp3,mp3float,aac,alac,ape,vorbis,opus,wmav1,wmav2,wmapro,wmalossless,dsd_*,dst,pcm_*,adpcm_ms,adpcm_ima_wav' \
    --enable-encoder=pcm_s16le --enable-muxer=null,md5 \
    --enable-filter=ebur128,ametadata,aresample,aformat,anull,atrim > configure.log 2>&1 || { tail -5 configure.log; return 1; }
  make -j5 ffmpeg > make.log 2>&1 || { grep -m5 error make.log; return 1; }
}
python_for() {  # $1 = arm64 or x86_64
  local a=${1/arm64/aarch64}; local d="$OUT/python-$1"
  uv python install -q --install-dir "$W/py" "cpython-3.12-macos-$a-none"
  rm -rf "$d"; cp -R "$(ls -d "$W"/py/cpython-3.12.*-macos-$a-none | head -1)" "$d"
  uv pip install -q --python-platform "$a-apple-darwin" --python-version 3.12 --only-binary :all: --target "$d/lib/python3.12/site-packages" "mutagen==1.47.0" "pillow>=11,<13"
  cd "$d"; rm -rf include share lib/tcl* lib/tk* lib/itcl* lib/thread* lib/pkgconfig lib/python3.12/{test,idlelib,tkinter,turtledemo,ensurepip,lib2to3,pydoc_data,config-*} lib/python3.12/site-packages/{pip,pip-*,setuptools*,bin,share,README.txt} lib/python3.12/lib-dynload/_tkinter* 
  find bin -type l ! -name python3 -delete; find bin -type f ! -name python3.12 -delete; ln -sf python3.12 bin/python3
  find . -name __pycache__ -type d -prune -exec rm -rf {} +
  uv run -q --no-project --python 3.12 python -m compileall -q --invalidation-mode unchecked-hash -s "$d" lib/python3.12 || true
}
brew fetch -q --build-from-source ffmpeg
mkdir "$W/src"; tar xf "$(brew --cache --build-from-source ffmpeg)" -C "$W/src" --strip-components 1
ffmpeg_for arm64 & A=$!; ffmpeg_for x86_64 & B=$!; python_for arm64 & C=$!; python_for x86_64 & D=$!
wait $A; wait $B; wait $C; wait $D
lipo -create "$W/arm64/ffmpeg" "$W/x86_64/ffmpeg" -output "$OUT/ffmpeg"; strip "$OUT/ffmpeg"; codesign --force -s - "$OUT/ffmpeg"
cp "$W/src/COPYING.LGPLv2.1" "$OUT/FFmpeg license.txt"; cat "$W/src/RELEASE" > "$OUT/FFmpeg version.txt"
rm -rf "$W"; echo "tools ready"
