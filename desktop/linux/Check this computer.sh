#!/bin/sh
# Tests DAPtimizer's engine with made-up songs in a temporary folder. It doesn't touch your music.
cd "$(dirname "$0")" || exit 1
command -v ffmpeg >/dev/null || echo "ffmpeg isn't installed yet. See Read me first.txt."
exec engine/python/bin/python3 -I -B -u engine/self_test.py
