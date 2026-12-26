"""Checks the engine on this computer, using made-up songs in a temporary folder. Nothing else is changed.

  python self_test.py          needs Python 3.12, "pip install mutagen pillow", and ffmpeg beside this file or installed
"""
import json, math, os, struct, subprocess, sys, tempfile, wave
from pathlib import Path

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE))
import host


def song(path, title, artist, album, track, tone):
    from mutagen.id3 import TALB, TIT2, TPE1, TRCK
    from mutagen.wave import WAVE
    path.parent.mkdir(parents=True, exist_ok=True)
    with wave.open(str(path), "wb") as f:
        f.setnchannels(1), f.setsampwidth(2), f.setframerate(44100)
        f.writeframes(b"".join(struct.pack("<h", int(9000 * math.sin(i * tone / 7000))) for i in range(44100 * 3)))
    w = WAVE(path)
    w.add_tags()
    for frame, text in ((TIT2, title), (TPE1, artist), (TALB, album), (TRCK, str(track))):
        w.tags.add(frame(encoding=3, text=text))
    w.save()


def main():
    failed = 0

    def check(what, good, more=""):
        nonlocal failed
        failed += not good
        print("ok  " if good else "FAIL", what, "" if good else more)

    with tempfile.TemporaryDirectory(prefix="daptimizer-test-") as tmp:
        tmp = Path(tmp).resolve()
        lib, state = tmp / "Music", tmp / "state"
        song(lib / "Bj\u00f6rk" / "D\u00e9but" / "01.wav", "H\u00e9llo \u65e5\u672c", "Bj\u00f6rk feat. Drake", "D\u00e9but", 1, 440)
        song(lib / "Bj\u00f6rk" / "D\u00e9but" / "02.wav", "Two", "Bj\u00f6rk", "D\u00e9but", 2, 660)
        env = {**os.environ, "DAPTIMIZER_TEST_STATE": str(state)}

        def run(script, *args, req=None):
            if req is not None:
                (tmp / "req.json").write_text(json.dumps(req), encoding="utf-8")
                args += "--list", str(tmp / "req.json")
            p = subprocess.Popen([sys.executable, "-B", "-u", str(HERE / script), str(lib), *args], stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=subprocess.PIPE, env=env)
            out, err = p.stdout.read(), p.stderr.read()
            p.wait()
            events = [json.loads(x) for x in out.decode("utf-8").splitlines()]
            bad = err.decode("utf-8", "replace")[-600:] or next((e.get("detail") or e["text"] for e in events if e["type"] == "error"), "")
            return {e["type"]: e for e in events}, [e for e in events if e["type"] == "album"], bad

        # this computer's own functions
        f = tmp / "piece.bin"
        for size in (0, 1, 4096, (1 << 20) + 7):
            f.write_bytes(os.urandom(size))
            check(f"reading {size} bytes back from the drive", b"".join(host.read_back(f, 1 << 20)) == f.read_bytes())
        a = host.lock(tmp / "lock")
        check("a second run is kept out", a and host.lock(tmp / "lock") is None)
        a.close()
        (tmp / "new.bin").write_bytes(b"new")
        host.replace(tmp / "new.bin", f)
        check("replacing a file", f.read_bytes() == b"new")
        if host.WINDOWS:
            (tmp / "new.bin").write_bytes(b"newer")
            with open(f, "rb"):
                try:
                    host.replace(tmp / "new.bin", f)
                    check("a file open elsewhere is refused", False)
                except host.InUse:
                    check("a file open elsewhere is refused", True)
        check("free space", host.space(tmp)[0] > 0)
        print("\nConnected drives. A player or card should say card: True, and other drives card: False.")
        for m in host.mounts():
            print("    ", m, {k: v for k, v in (host.drive(m) or {}).items() if k != "id"})
        print()

        # the engine from start to finish
        before = {p: p.read_bytes() for p in lib.rglob("*.wav")}
        got, albums, bad = run("daptimizer.py", "--app", "scan", "--offline")
        check("checking a library", "scanned" in got and len(albums) == 1, bad)
        got, _, bad = run("daptimizer.py", "--app", "apply", "--offline", req=[k for x in albums for k in x["keys"]])
        check("optimizing", got.get("done", {}).get("changed") == 2 and not got["done"]["problems"], bad or got)
        got, _, bad = run("playlists.py", "songs")
        paths = sorted(s["path"] for s in got.get("songs", {}).get("songs", []))
        check("song paths use /", paths == ["Bj\u00f6rk/D\u00e9but/01.wav", "Bj\u00f6rk/D\u00e9but/02.wav"], bad or paths)
        for style in ("q2-pod", "q2-stock", "echo-stock"):
            got, _, bad = run("playlists.py", "save", req={"format": style, "name": "Test " + style, "paths": paths})
            check(f"saving a playlist ({style})", "saved" in got, bad)
        got, _, bad = run("sync.py", "cards")
        check("looking for cards", "cards" in got, bad)
        got, _, bad = run("daptimizer.py", "--app", "undo")
        check("undo", "undone" in got and not got["undone"]["problems"], bad or got)
        from mutagen.wave import WAVE
        names = [str(WAVE(p).tags["TPE1"]) for p in sorted(before)]
        check("undo brings the artist back", names == ["Bj\u00f6rk feat. Drake", "Bj\u00f6rk"], names)
        check("no temporary files are left", not list(lib.rglob(".daptmp-*")))
    print("\nEverything passed." if not failed else f"\n{failed} checks failed.")
    return failed


if __name__ == "__main__":
    sys.exit(bool(main()))
