#!/usr/bin/env python3
"""Checks the engine against bugs that were fixed, using made-up songs and simulated cards (disk images). Real music and players are never touched.

  app/tools/python-arm64/bin/python3 tests/checks.py [ENGINE FOLDER] [words in the names of the checks to run]

Needs an ffmpeg that can write FLAC and MP3 (brew install ffmpeg). Mac only.
"""
import io, json, os, re, shutil, signal, subprocess, sys, tempfile, time, uuid
from pathlib import Path

HERE = Path(__file__).resolve().parent
ENGINE = Path(sys.argv[1]).resolve() if len(sys.argv) > 1 else HERE.parent
ONLY = [x.lower() for x in sys.argv[2:]]
MAKE = shutil.which("ffmpeg") or "/opt/homebrew/bin/ffmpeg"
import mutagen
from mutagen.aiff import AIFF
from mutagen.flac import FLAC, Picture
from mutagen.id3 import ID3, TALB, TDAT, TIT2, TPE1, TPE2, TRCK, TSOP, TYER
from mutagen.mp3 import MP3
from mutagen.wave import WAVE
from PIL import Image

TMP = Path(tempfile.mkdtemp(prefix="daptimizer-checks-")).resolve()
results, mounted, CHECKS = [], [], []


def check(what, good, more=""):
    results.append(bool(good))
    print("  ok  " if good else "  FAIL", what, "" if good else f"   [{str(more)[:400]}]", flush=True)


def test(f):
    CHECKS.append(f)
    return f


def audio(path, tone=440, secs=2, loud=0.3):
    path.parent.mkdir(parents=True, exist_ok=True)
    subprocess.run([MAKE, "-v", "error", "-y", "-f", "lavfi", "-i", f"sine={tone}:duration={secs}:sample_rate=44100,volume={loud * 8}", "-ac", "2", "-bitexact", str(path)], check=True)


def flac(path, title, artist="Band", album="Album", track=1, tone=440, by=None, secs=2, loud=0.3, picture=None, **more):
    audio(path, tone, secs, loud)
    f = FLAC(path)
    f.delete()
    f.update({"title": title, "artist": artist, "album": album, "albumartist": by or artist, "tracknumber": str(track), **more})
    if picture:
        p = Picture()
        p.type, p.data, p.mime = 3, picture, "image/jpeg"
        f.add_picture(p)
    f.save()
    return path


def later(path, secs=60):
    """As if the file was saved a while after the sync, since times on a card are only right to 2 seconds."""
    t = path.stat().st_mtime + secs
    os.utime(path, (t, t))


def jpeg(color, side=600):
    b = io.BytesIO()
    Image.new("RGB", (side, side), color).save(b, "JPEG")
    return b.getvalue()


class World:
    """A computer of its own for one check: its own undo data, caches and home folder."""
    def __init__(self):
        self.dir = TMP / uuid.uuid4().hex[:6]
        self.home, self.state = self.dir / "home", self.dir / "state"
        self.home.mkdir(parents=True), self.state.mkdir()
        self.lib = self.dir / "Music Library"
        self.lib.mkdir()
        self.card = None

    def env(self):
        return {**os.environ, "HOME": str(self.home), "DAPTIMIZER_TEST_STATE": str(self.state), "DAPTIMIZER_TEST_CARD": str(self.card or "/nowhere"), "PYTHONDONTWRITEBYTECODE": "1"}

    def run(self, script, *args, req=None, watch=None, folder=None):
        if req is not None:
            f = self.dir / f"req-{uuid.uuid4().hex[:6]}.json"
            f.write_text(json.dumps(req), encoding="utf-8")
            args += "--list", str(f)
        p = subprocess.Popen([sys.executable, "-B", "-u", str(ENGINE / script), str(folder or self.lib), *args], stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=subprocess.PIPE, env=self.env())
        events = []
        for line in p.stdout:
            e = json.loads(line)
            events.append(e)
            if watch:
                watch(e, p)
        err = p.stderr.read().decode()
        p.wait()
        out = {e["type"]: e for e in events}
        out["albums"] = [e for e in events if e["type"] == "album"]
        if err:
            out["stderr"] = err[-500:]
        return out

    def scan(self, *a):
        return self.run("daptimizer.py", "--app", "scan", "--offline", *a)

    def optimize(self, *a):
        keys = [k for x in self.scan(*a)["albums"] for k in x["keys"]]
        return self.run("daptimizer.py", "--app", "apply", "--offline", *a, req=keys)["done"]

    def request(self, **more):
        return {"card": str(self.card), "firmware": "q2-pod", "layout": None, "picks": None, "playlists": True, "remove": False, "verify": True, "update": True,
                "log": True, "auto": False, "bring": False, "agreed": 0, "agreed_replace": 0, **more}

    def plan(self, **more):
        return self.run("sync.py", "plan", req=self.request(**more))

    def sync(self, watch=None, **more):
        return self.run("sync.py", "sync", req=self.request(**more), watch=watch)


def image(kind, size="200m"):
    """A simulated drive. Returns where it is mounted."""
    name = "DT" + uuid.uuid4().hex[:6].upper()
    fs = {"exfat": "ExFAT", "fat32": "MS-DOS FAT32", "apfs": "APFS"}[kind]
    subprocess.run(["hdiutil", "create", "-quiet", "-size", size, "-fs", fs, "-volname", name, "-layout", "GPTSPUD" if kind == "apfs" else "MBRSPUD", str(TMP / name)], check=True)
    subprocess.run(["hdiutil", "attach", "-quiet", "-nobrowse", str(TMP / name) + ".dmg"], check=True)
    p = Path("/Volumes") / name
    assert os.path.ismount(p), p
    mounted.append(p)
    return p


def detach(p):
    subprocess.run(["hdiutil", "detach", "-quiet", "-force", str(p)])
    if p in mounted and not os.path.ismount(p):
        mounted.remove(p)


def shift(root, secs):
    """What a clock or time-zone change does to the times on a FAT32 card."""
    n = 0
    for p in root.rglob("*"):
        if p.is_file() and not any(x.startswith(".") for x in p.relative_to(root).parts):
            t = p.stat().st_mtime + secs
            os.utime(p, (t, t))
            n += 1
    return n


# ---------- the checks ----------
@test
def bug1_library_at_the_top_of_a_drive():
    for kind in ("apfs", "exfat"):
        w = World()
        w.lib = image(kind)
        flac(w.lib / "Band/Album/01.flac", "One")
        r = w.run("playlists.py", "save", req={"format": "q2-pod", "name": "Mix", "paths": ["Band/Album/01.flac"]})
        check(f"{kind}: the playlist is saved", "saved" in r, r)
        r = w.scan()
        check(f"{kind}: the library still opens after saving a Q2 playlist", "scanned" in r, r.get("error"))
        (w.lib / ".q2").mkdir()
        check(f"{kind}: a drive with the player's own files is refused", "error" in w.scan())
    w = World()
    w.lib = image("exfat")
    flac(w.lib / "Band/Album/01.flac", "One")
    (w.lib / "_explaylist_data").mkdir()
    check("a drive that came with the Q2's playlist folder is refused", "error" in w.scan())


@test
def bug2_year_in_id3v23():
    w = World()
    kinds = {".mp3": MP3, ".aiff": AIFF, ".wav": WAVE}
    for ext, kind in kinds.items():
        p = w.lib / f"Band/Album {ext[1:]}/01{ext}"
        audio(p)
        f = kind(p)
        if f.tags is None:
            f.add_tags()
        f.tags.clear()
        for x in (TIT2(1, ["One"]), TPE1(1, ["Band feat. Guest"]), TALB(1, ["Album"]), TRCK(1, ["1"]), TYER(1, ["1999"]), TDAT(1, ["2503"]), TSOP(1, ["Band, The"])):
            f.tags.add(x)
        f.save(v2_version=3)
        assert b"TYER" in p.read_bytes()
    done = w.optimize("--feat", "off")
    check("the songs were changed", done["changed"] == 3, done)
    for step in ("optimizing", "undoing"):
        for ext, kind in kinds.items():
            p = next(w.lib.rglob("*" + ext))
            raw, tags = p.read_bytes(), kind(p).tags
            check(f"{ext}: after {step}, the year is stored as TYER", b"TYER" in raw and b"TDRC" not in raw)
            check(f"{ext}: after {step}, the day and the sort name are kept", str(tags.get("TDRC")) == "1999-03-25" and "TSOP" in tags and tags.version[1] == 3, dict(tags))
        w.run("daptimizer.py", "--app", "undo")


@test
def bug3_undo_keeps_later_edits():
    w = World()
    red, blue, green = jpeg("red"), jpeg("blue", 300), jpeg("green", 300)
    songs = [flac(w.lib / f"Band/Album/0{i}.flac", f"Song {i}", "Band feat. Guest", track=i, tone=300 + 100 * i, by="Band", picture=red) for i in (1, 2, 3, 4)]
    cover = w.lib / "Band/Album/cover.jpg"
    cover.write_bytes(red)
    before = {p: p.read_bytes() for p in songs}
    w.optimize()
    a, b, c, d = map(FLAC, songs)
    assert a["artist"] == ["Band"] and c.pictures[0].data != red
    a["artist"] = ["My Own Name"]
    a.save()
    p = Picture()
    p.type, p.data, p.mime = 3, blue, "image/jpeg"
    b.clear_pictures(), b.add_picture(p), b.save()
    c["title"] = ["New title"]
    c.save()
    cover.write_bytes(green)
    u = w.run("daptimizer.py", "--app", "undo")["undone"]
    a, b, c, d = map(FLAC, songs)
    check("an artist typed in after the run stays", a["artist"] == ["My Own Name"], a["artist"])
    check("the rest of that song is put back", a.pictures[0].data == red and "replaygain_track_gain" not in a)
    check("a cover changed after the run stays", b.pictures[0].data == blue)
    check("the rest of that song is put back too", b["artist"] == ["Band feat. Guest"])
    check("a folder image changed after the run stays", cover.read_bytes() == green)
    check("a song with another tag edited is put back", c["artist"] == ["Band feat. Guest"] and c.pictures[0].data == red and c["title"] == ["New title"])
    check("a song nobody edited is put back", d["artist"] == ["Band feat. Guest"] and d.pictures[0].data == red)
    check("it says what it left alone", len(u["problems"]) == 3, u)
    check("that run can't be undone twice", w.scan()["scanned"]["undo"] is None)
    # the usual case, for every kind of file
    w = World()
    for ext in (".mp3", ".flac", ".wav", ".aiff", ".m4a", ".ogg", ".opus", ".wma"):
        p = w.lib / f"Band/{ext[1:]}/01{ext}"
        try:
            audio(p)
        except subprocess.CalledProcessError:
            continue
        f = mutagen.File(p, easy=ext in (".mp3", ".m4a"))
        if ext in (".wav", ".aiff"):
            if f.tags is None:
                f.add_tags()
            f.tags.add(TIT2(3, ["T"])), f.tags.add(TPE1(3, ["Band feat. Guest"])), f.tags.add(TALB(3, [ext]))
        elif ext == ".wma":
            f["Title"], f["Author"], f["WM/AlbumTitle"] = "T", "Band feat. Guest", ext
        else:
            if f.tags is None:
                f.add_tags()
            f["title"], f["artist"], f["album"] = ["T"], ["Band feat. Guest"], [ext]
        f.save()
        (p.parent / "cover.jpg").write_bytes(red)
    before = json.dumps(tags_of(w))
    n = w.optimize("--tidy")["changed"]
    changed = json.dumps(tags_of(w))
    u = w.run("daptimizer.py", "--app", "undo")["undone"]
    check(f"undo puts back all {n} kinds of file that nobody edited", n >= 6 and changed != before and not u["problems"] and json.dumps(tags_of(w)) == before, u)


def tags_of(w):
    r = w.run("playlists.py", "tags", req=sorted(str(p) for p in w.lib.rglob("*") if p.suffix in (".mp3", ".flac", ".wav", ".aiff", ".m4a", ".ogg", ".opus", ".wma")))
    return [[s["file"], s["tags"], s["more"]] for s in r["tags"]["songs"]]


@test
def bug4_clock_change_on_fat32():
    for hours in (1, -7, 5.5):
        w = World()
        w.card = image("fat32")
        for n, album in enumerate(("First", "Second")):
            for i in (1, 2, 3):
                flac(w.lib / f"Band/{album}/0{i}.flac", f"{album} {i}", album=album, track=i, tone=300 + 90 * i + 40 * n)
        w.run("playlists.py", "save", req={"format": "q2-pod", "name": "Mix", "paths": ["Band/First/01.flac"]})
        s = w.sync()["synced"]
        assert s["new"] == 6 and not s["problems"], s
        shift(w.card, hours * 3600)
        p = w.plan(remove=True, picks=["Band\x01First"])["plan"]
        check(f"{hours:+} hours: Remove finds the app's own copies", p["remove"] == 3, p)
        f = FLAC(w.lib / "Band/First/01.flac")
        f["title"] = ["First 1, edited"]
        f.save()
        later(w.lib / "Band/First/01.flac")
        p = w.plan(remove=True, picks=["Band\x01First"])["plan"]
        check(f"{hours:+} hours: an edited song counts as the app's own copy", p["updated"] == 1 and p["theirs"] == 0 and p["new"] == 0, p)
        s = w.sync(remove=True, picks=["Band\x01First"], agreed=3)
        check(f"{hours:+} hours: syncing removes and updates them", s.get("synced", {}).get("removed") == 3 and s["synced"]["updated"] == 1, s)
    # a file somebody changed is still theirs
    w = World()
    w.card = image("fat32")
    for i in (1, 2, 3):
        flac(w.lib / f"Band/Album/0{i}.flac", f"Song {i}", track=i, tone=300 + 90 * i)
    w.sync()
    for secs, what in ((1234, "a file changed later"), (3600, "one file changed exactly an hour later")):
        x = next(p for p in sorted(w.card.rglob("*.flac")) if p.name[0] != ".")
        t = x.stat().st_mtime
        os.utime(x, (t + secs, t + secs))
        p = w.plan(remove=True, picks=[])["plan"]
        check(f"{what} is never removed", p["remove"] == 2, p)
        os.utime(x, (t, t))


@test
def bug5_library_drive_disconnects():
    for what in ("library", "card"):
        w = World()
        w.lib, w.card = image("exfat", "500m"), image("exfat", "500m")
        for i in range(1, 9):
            p = w.lib / f"Band/Album/0{i}.wav"
            p.parent.mkdir(parents=True, exist_ok=True)
            subprocess.run([MAKE, "-v", "error", "-y", "-f", "lavfi", "-i", f"anoisesrc=d=200:r=44100:a=0.1:seed={i}", "-ac", "2", str(p)], check=True)
            f = WAVE(p)
            f.add_tags()
            f.tags.add(TIT2(1, [f"Song {i}"])), f.tags.add(TPE1(1, ["Band"])), f.tags.add(TALB(1, ["Album"])), f.save()
        pulled = []

        def watch(e, p):
            if e["type"] == "progress" and e["text"].startswith("Copying") and not pulled:
                p.send_signal(signal.SIGSTOP)  # held still in the middle of a song while the drive goes
                pulled.append(1)
                detach(w.lib if what == "library" else w.card)
                p.send_signal(signal.SIGCONT)
        r = w.sync(watch=watch)
        s = r.get("synced", {})
        check(f"{what}: it reports that it stopped", pulled and s.get("stopped") is True, r)
        check(f"{what}: one message instead of one for every song", len(s.get("problems", [])) == 1, s)
        text = " ".join(s.get("problems", []))
        check(f"{what}: the message names the right drive", ("library" in text and "card was" not in text) if what == "library" else text.startswith("The card was disconnected"), text)
        if what == "library":  # connected again, it carries on
            subprocess.run(["hdiutil", "attach", "-quiet", "-nobrowse", str(TMP / w.lib.name) + ".dmg"], check=True)
            mounted.append(w.lib)
            s = w.sync()["synced"]
            check("library: connecting it again finishes the sync", not s["problems"] and len([p for p in w.card.rglob("*.wav") if p.name[0] != "."]) == 8, s)


@test
def bug6_bring_in():
    w = World()
    w.card = image("exfat")
    flac(w.lib / "loose one.flac", "Loose One", album="Loose", track=2, tone=300)
    flac(w.lib / "Elsewhere/A/01.flac", "Known", album="Known", track=1, tone=310)
    flac(w.card / "Music/Band/Loose/01.flac", "New One", album="Loose", track=1, tone=400)
    (w.card / "Music/Band/Loose/cover.jpg").write_bytes(jpeg("red", 200))
    flac(w.card / "Music/Band/Known/02.flac", "New Two", album="Known", track=2, tone=500)
    flac(w.card / "Music/Band/Twice/01.flac", "Twice", album="Twice", track=1, tone=600)
    shutil.copy(w.card / "Music/Band/Twice/01.flac", w.card / "Music/copy of twice.flac")
    flac(w.card / "Music/Band/Twice/02.flac", "Interlude", album="Twice", track=2, tone=610)
    flac(w.card / "Music/Band/Twice/03.flac", "Interlude", album="Twice", track=3, tone=620)
    (w.card / ".q2").mkdir()
    found = w.run("sync.py", "find", req={"card": str(w.card)})["found"]
    check("a song that's on the card twice is listed once", found["new"] == 5, found)
    songs = sorted(str(p.relative_to(w.card)) for p in w.card.rglob("*.flac") if p.name[0] != ".")
    b = w.run("sync.py", "bring", req={"card": str(w.card), "songs": songs}).get("brought", {})
    have = sorted(str(p.relative_to(w.lib)) for p in w.lib.rglob("*.flac"))
    check("every song is brought in", b.get("new") == 5 and not b["problems"], b)
    check("a song whose album sits loose gets a folder", "Band/Loose/01 New One.flac" in have, have)
    check("a song whose album has a folder goes there", "Elsewhere/A/02 New Two.flac" in have, have)
    check("a song that's on the card twice comes in once", sum("Twice" in Path(p).name for p in have) == 1, have)
    check("two songs with one title are both kept", sum("Interlude" in p for p in have) == 2, have)
    check("no cover is put at the top of the library", not (w.lib / "cover.jpg").exists())


def gains(folder):
    return {p.name: FLAC(p).get("replaygain_album_gain", [None])[0] for p in sorted(folder.rglob("*.flac"))}


@test
def bug7_album_volume():
    w = World()
    for i in (1, 2):
        flac(w.lib / f"Band/Album/0{i}.flac", f"Song {i}", track=i, tone=300 + 90 * i, loud=.05)
    w.optimize()
    first = FLAC(w.lib / "Band/Album/01.flac")
    flac(w.lib / "Band/Album/03.flac", "Loud", track=3, tone=700, loud=.5)
    changes = w.scan()["albums"][0]["changes"]
    time.sleep(1.1)  # runs are named by the second
    check("the preview counts every song that will change", ["volume", "Level the volume", "3 songs"] in changes, changes)
    w.optimize()
    g = gains(w.lib)
    check("one album volume after adding a song", len(set(g.values())) == 1 and None not in g.values(), g)
    check("it's a new one", g["01.flac"] != first["replaygain_album_gain"][0], g)
    check("the song volumes stay", FLAC(w.lib / "Band/Album/01.flac")["replaygain_track_gain"] == first["replaygain_track_gain"])
    check("nothing is left to do", not w.scan()["albums"][0]["changes"])
    w.run("daptimizer.py", "--app", "undo")
    g = gains(w.lib)
    check("undo brings the old album volume back", g["01.flac"] == g["02.flac"] == first["replaygain_album_gain"][0] and g["03.flac"] is None, g)
    # a set of discs
    w = World()
    flac(w.lib / "Band/Set/CD1/01.flac", "Quiet", album="Set", tone=400, loud=.05, discnumber="1")
    w.optimize()
    flac(w.lib / "Band/Set/CD2/01.flac", "Loud", album="Set", tone=600, loud=.5, discnumber="2")
    w.optimize()
    vals = [FLAC(p)["replaygain_album_gain"][0] for p in sorted(w.lib.rglob("*.flac"))]
    check("one album volume after adding a disc", len(set(vals)) == 1, vals)
    # tags from another program, all in agreement
    w = World()
    for i in (1, 2):
        flac(w.lib / f"Band/Album/0{i}.flac", f"Song {i}", track=i, tone=300 + 90 * i, replaygain_track_gain="-3.00 dB", replaygain_track_peak="0.5", replaygain_album_gain="-4.00 dB", replaygain_album_peak="0.5")
    w.optimize()
    check("volume tags that already agree are kept", set(gains(w.lib).values()) == {"-4.00 dB"}, gains(w.lib))


@test
def bug8_renaming_playlists():
    w = World()
    for i in (1, 2):
        flac(w.lib / f"Band/Album/0{i}.flac", f"Song {i}", track=i, tone=300 + 90 * i)
    paths = ["Band/Album/01.flac", "Band/Album/02.flac"]
    save = lambda **k: w.run("playlists.py", "save", req={"format": "q2-pod", "paths": paths, "replace": False, **k})
    lists = lambda: sorted(p.name for p in (w.lib / "_explaylist_data").iterdir())
    r = save(name="AC/DC")
    check("a name with a slash is saved", r.get("saved", {}).get("name") == "AC-DC", r)
    r = save(name="AC/DC", old="_explaylist_data/AC-DC.m3u", rename=True)
    check("saving it again doesn't ask to replace its own file", "saved" in r, r)
    r = save(name="Rock", old="_explaylist_data/AC-DC.m3u", rename=True)
    check("renaming leaves one playlist", "saved" in r and lists() == ["Rock.m3u"], lists())
    r = save(name="rock", old="_explaylist_data/Rock.m3u", rename=True)
    check("changing only capital letters works", "saved" in r and lists() == ["rock.m3u"], (r, lists()))
    save(name="Other", paths=paths[:1])
    r = save(name="Other", old="_explaylist_data/rock.m3u", rename=True)
    check("it asks before replacing another playlist", "exists" in r and lists() == ["Other.m3u", "rock.m3u"], (r, lists()))
    r = save(name="Second", old="_explaylist_data/Other.m3u")
    check("a new playlist from the same songs doesn't remove the first", "saved" in r and lists() == ["Other.m3u", "Second.m3u", "rock.m3u"], lists())
    r = save(name="rock", format="echo-pod", old="_explaylist_data/rock.m3u", rename=True)
    check("saving for another player keeps this one", "saved" in r and "rock.m3u" in lists() and (w.lib / "Playlists/rock.m3u").exists(), r)
    outside = w.dir / "outside.m3u"
    outside.write_text("x")
    save(name="Third", old="../outside.m3u", rename=True)
    check("only playlists in the library can be renamed", outside.exists())


def inside(w, code, *args):
    """Runs a few lines with the engine loaded, to imitate trouble that can't be made for real."""
    f = w.dir / "inside.py"
    f.write_text("import sys, os, json, time\nfrom pathlib import Path\nsys.path.insert(0, sys.argv.pop(1))\n" + code)
    p = subprocess.run([sys.executable, "-B", str(f), str(ENGINE), *map(str, args)], env=w.env(), capture_output=True, text=True, stdin=subprocess.DEVNULL)
    return p.stdout + p.stderr


@test
def also1_library_drive_with_read_errors():
    w = World()
    w.card = image("exfat")
    for i in (1, 2, 3):
        flac(w.lib / f"Band/Album/0{i}.flac", f"Song {i}", track=i, tone=300 + 90 * i)
    (w.dir / "req.json").write_text(json.dumps(w.request()))
    out = inside(w, """
import builtins, errno, io, sync
class Bad(io.RawIOBase):
    def readable(self): return True
    def read(self, *a): raise OSError(errno.EIO, "Input/output error")
sync.open = lambda p, *a, **k: Bad() if str(p).endswith("Album/02.flac") and str(p).startswith(sys.argv[1]) else builtins.open(p, *a, **k)
sync.q.JSON = True
sync.sync(Path(sys.argv[1]), json.loads(Path(sys.argv[2]).read_text()))
""", w.lib, w.dir / "req.json")
    s = next((json.loads(l) for l in out.splitlines() if '"synced"' in l), {})
    text = " ".join(s.get("problems", ["?"]))
    check("a song that can't be read from the library isn't called a disconnected card", "card was" not in text and "02.flac" in text, s or out)
    check("the other songs are still copied", s.get("new") == 2 and s["stopped"] is False, s or out)


@test
def also2_cover_search_is_throttled():
    w = World()
    flac(w.lib / "Band/Album/01.flac", "One", loud=.3)
    out = inside(w, """
import types, urllib.error, daptimizer as q
asked = []
def fetch(url):
    asked.append(url)
    if "itunes" in url: raise urllib.error.HTTPError(url, 403, "Forbidden", {}, None)
    return b'{"data": []}'
q.fetch, q.JSON = fetch, True
opt = types.SimpleNamespace(size=320, feat="off", tidy=False, relevel=False, offline=False, no_covers=False, no_artist=False, no_volume=False, hidden={})
q.app_scan(Path(sys.argv[1]), opt)
q.search_cover("Band", "Another Album"), q.search_cover("Band", "Third Album")
print("asked", sum("itunes" in u for u in asked))
""", w.lib)
    check("it says that the search didn't work, not that there is no cover", "couldn't be searched" in out and "No cover found" not in out, out)
    check("it stops asking a site that is busy", "asked 1" in out, out)


@test
def also3_old_thumbnails():
    w = World()
    flac(w.lib / "Band/Album/01.flac", "One", picture=jpeg("red"))
    cache = w.home / "Library/Caches/DAPtimizer"
    cache.mkdir(parents=True)
    old, new = cache / "0000.jpg", cache / "1111.jpg"
    old.write_bytes(b"x"), new.write_bytes(b"x"), later(old, -100 * 86400)
    thumb = w.scan()["albums"][0]["thumb"]
    later(Path(thumb), -100 * 86400)
    w.scan()
    check("small covers not shown for 90 days are cleared", not old.exists() and new.exists())
    check("one that is still in use stays", Path(thumb).exists())


@test
def also4_count_after_one_playlist():
    w = World()
    w.card = image("exfat")
    for i in (1, 2, 3, 4):
        flac(w.lib / f"Band/Album/0{i}.flac", f"Song {i}", track=i, tone=300 + 90 * i)
    w.run("playlists.py", "save", req={"format": "q2-pod", "name": "Mix", "paths": ["Band/Album/01.flac"]})
    w.sync()
    card = w.run("sync.py", "cards")["cards"]["cards"][0]
    log = lambda: w.run("sync.py", "log", req={"id": card["id"]})["log"]
    check("nothing is waiting after a full sync", log()["changed"] == 0, log())
    w.plan(only=["_explaylist_data/Mix.m3u"])
    check("checking one playlist doesn't mark other songs as changed", log()["changed"] == 0, log())
    w.sync(only=["_explaylist_data/Mix.m3u"])
    check("syncing one playlist doesn't either", log()["changed"] == 0, log())
    f = FLAC(w.lib / "Band/Album/03.flac")
    f["title"] = ["Song 3"]
    f["comment"] = ["edited"]
    f.save()
    later(w.lib / "Band/Album/03.flac")
    w.plan(only=["_explaylist_data/Mix.m3u"])
    check("a song that really changed still counts", log()["changed"] == 1, log())


@test
def playlists_on_the_player():
    w = World()
    w.card = image("exfat")
    for i in (1, 2, 3):
        flac(w.lib / f"Band/Album/0{i}.flac", f"Song {i}", track=i, tone=300 + 90 * i)
    song = lambda *n: [f"Band/Album/0{i}.flac" for i in n]
    save = lambda name, *n: w.run("playlists.py", "save", req={"format": "q2-pod", "name": name, "paths": song(*n), "replace": True})
    save("Mix", 1)
    save("Road", 2)
    w.sync()
    card = w.run("sync.py", "cards")["cards"]["cards"][0]
    log = lambda: w.run("sync.py", "log", req={"id": card["id"]})["log"]
    check("both playlists count as synced", log()["synced"] == {"Mix": "on", "Road": "on"} and not log()["lists"], log())
    save("New", 3)
    save("Mix", 1, 2)
    now = {"Mix": "changed", "Road": "on"}
    check("a changed one and a new one are told apart", log()["synced"] == now and sorted(log()["lists"]) == ["Mix", "New"], log())
    w.plan()
    check("looking at the card doesn't change that", log()["synced"] == now and sorted(log()["lists"]) == ["Mix", "New"], log())
    w.sync(only=["_explaylist_data/New.m3u"])
    check("syncing one leaves the others as they were", log()["synced"] == {**now, "New": "on"} and log()["lists"] == ["Mix"], log())
    w.plan(playlists=False)
    check("with Copy my playlists off, those on the card still count", log()["synced"] == {**now, "New": "on"}, log())
    (w.card / "_explaylist_data/Road.m3u").unlink()
    w.plan(playlists=False)
    check("one that was deleted from the card doesn't", log()["synced"] == {"Mix": "changed", "New": "on"}, log())
    w.sync()
    check("a full sync brings them all up to date", log()["synced"] == {"Mix": "on", "Road": "on", "New": "on"} and not log()["lists"], log())
    (w.card / "_explaylist_data/Own.m3u").write_text("../" + next(w.card.rglob("*1*.flac")).relative_to(w.card).as_posix() + "\n")
    save("Own", 3)
    w.sync()
    check("a playlist left out for the card's own isn't called synced, and isn't waiting", "Own" not in log()["synced"] and not log()["lists"], log())
    check("it says why", "its own playlist" in log()["why"].get("Own", "") and log()["stuck"] == ["Own"] and list(log()["why"]) == ["Own"], log())
    save("Own", 2, 3)
    check("also after it was changed here", log()["stuck"] == ["Own"] and not log()["lists"], log())
    w.sync(only=["_explaylist_data/New.m3u"])
    check("and after another one was synced", log()["stuck"] == ["Own"], log())
    (w.lib / "_explaylist_data/Gone.m3u").write_text("../Band/Album/missing.flac\n")
    check("one without any songs says so", "in your library" in log()["why"].get("Gone", "") and "Gone" in log()["stuck"] and "Gone" not in log()["lists"], log())
    (w.lib / "_explaylist_data/Gone.m3u").unlink()
    save("Fresh", 1)
    unticked = w.run("sync.py", "log", req={"id": card["id"], "settings": {"picks": [], "firmware": "q2-pod", "playlists": True, "remove": True}})["log"]
    check("one whose songs aren't ticked still waits, because its songs go along", "Fresh" in unticked["lists"] and not unticked["why"].get("Fresh"), unticked)
    (w.lib / "_explaylist_data/Fresh.m3u").unlink()
    long = w.run("sync.py", "log", req={"id": card["id"], "settings": {"firmware": "neo-ce", "playlists": True}})["log"]
    check("a firmware's limits aren't in the way of short ones", not long["why"], long)
    (w.lib / "Playlists").mkdir(exist_ok=True)
    (w.lib / "Playlists/Long.m3u").write_text("../Band/Album/01.flac\n" * 160)
    long = w.run("sync.py", "log", req={"id": card["id"], "settings": {"firmware": "neo-ce", "playlists": True}})["log"]
    check("one that's too long for the firmware says so", "up to 150" in long["why"].get("Long", "") and long["stuck"] == ["Long"] and "Long" not in long["lists"], long)
    (w.lib / "Playlists/Long.m3u").unlink()
    w.sync(playlists=False, remove=True, agreed=9)
    check("removed playlists don't count anymore", log()["synced"] == {}, log())


@test
def resume2_playlists_keep_songs_already_on_the_card():
    w = World()
    w.card = image("exfat")
    for i, by in enumerate(("Ann", "Bob", "Cat"), 1):
        flac(w.lib / f"{by}/Album/01.flac", f"Song {i}", artist=by, tone=300 + 90 * i)
    w.run("playlists.py", "save", req={"format": "q2-pod", "name": "Mix", "paths": [f"{x}/Album/01.flac" for x in ("Ann", "Bob", "Cat")]})
    lines = lambda: [x for x in (w.card / "_explaylist_data/Mix.m3u").read_text(encoding="utf-8").splitlines() if x[0] != "#"]
    w.sync(picks=["Ann\x01Album", "Bob\x01Album"])
    check("a song from an album that isn't ticked comes along", len(lines()) == 3, lines())
    p = w.plan(picks=["Ann\x01Album"], remove=True)["plan"]
    check("and stays when songs are removed, because its playlist needs it", p["remove"] == 0 and p["playlists"] == [], p)
    w.run("playlists.py", "save", req={"format": "q2-pod", "name": "Mix", "paths": [f"{x}/Album/01.flac" for x in ("Ann", "Bob")], "replace": True})
    p = w.plan(picks=["Ann\x01Album"], remove=True)["plan"]
    check("a song that left the playlist is removed", p["remove"] == 1 and p["playlists"] == [["Mix", 0]], p)
    w.sync(picks=["Ann\x01Album"], remove=True, agreed=9)
    check("and every line still opens a song", len(lines()) == 2 and all((w.card / "_explaylist_data" / x).is_file() for x in lines()), lines())


@test
def resume_after_a_disconnect():
    w = World()
    w.card = image("exfat", "400m")
    for i in range(1, 7):
        p = w.lib / f"Band/Album/0{i}.wav"
        p.parent.mkdir(parents=True, exist_ok=True)
        subprocess.run([MAKE, "-v", "error", "-y", "-f", "lavfi", "-i", f"anoisesrc=d=150:r=44100:a=0.1:seed={i}", "-ac", "2", str(p)], check=True)
        f = WAVE(p)
        f.add_tags()
        f.tags.add(TIT2(1, [f"Song {i}"])), f.tags.add(TPE1(1, ["Band"])), f.tags.add(TALB(1, ["Album"])), f.save()
    songs = lambda: sorted(p for p in (w.card / "Music").rglob("*.wav") if p.name[0] != ".")
    unfinished = lambda: w.run("sync.py", "cards")["cards"]["cards"][0]["unfinished"]
    back = lambda: (subprocess.run(["hdiutil", "attach", "-quiet", "-nobrowse", str(TMP / w.card.name) + ".dmg"], check=True), mounted.append(w.card))

    def at(n, act):
        seen = []

        def watch(e, p):
            if e["type"] == "progress" and e["text"].startswith(f"Copying {n} ") and not seen:
                seen.append(1)
                act(p)
        return watch

    def pull(p):
        p.send_signal(signal.SIGSTOP)
        detach(w.card)
        p.send_signal(signal.SIGCONT)

    def stop(p):
        p.stdin.write(b"stop\n"), p.stdin.flush()
    w.sync()
    check("nothing to pick up after a full sync", unfinished() is None and len(songs()) == 6, unfinished())
    theirs = songs()[4]  # somebody else's version of one song, and two songs missing
    f = WAVE(theirs)
    f.tags.add(TPE2(1, ["Someone"])), f.save(), later(theirs)
    for x in songs()[:3]:
        x.unlink()
    p = w.plan()["plan"]
    check("a sync that wasn't cut short is never approved", p["approved"] is False and p["theirs"] == 1 and p["new"] == 3, p)
    s = w.sync(watch=at(1, pull), agreed_replace=1)["synced"]
    check("a pulled card says how to carry on", s["stopped"] and "pick up where it left off" in s["problems"][0], s)
    back()
    u = unfinished()
    check("the app is told what was left", u and 2 <= u["left"] <= 4 and u["only"] == [], u)
    p = w.plan()["plan"]
    check("finishing it is approved, with the replacement agreed to before", p["approved"] is True and p["theirs"] == 1, p)
    f = WAVE(songs()[-1])
    f.tags.add(TPE2(1, ["Someone"])), f.save(), later(songs()[-1])
    p = w.plan()["plan"]
    check("a replacement that wasn't agreed to needs a look first", p["approved"] is False and p["theirs"] == 2, p)
    check("so does other firmware", w.plan(firmware="q2-stock")["plan"]["approved"] is False)
    s = w.sync(agreed_replace=2)["synced"]
    check("finishing it clears the reminder", not s["problems"] and unfinished() is None and len(songs()) == 6, s)
    for x in songs()[:4]:
        x.unlink()
    w.sync(watch=at(1, stop))
    check("pressing Stop isn't something to pick up", unfinished() is None, unfinished())
    for x in songs():
        x.unlink()
    w.sync(watch=at(1, lambda p: p.kill()))
    check("a crash is", bool(unfinished()), unfinished())
    w.sync(by_itself=True)
    check("an automatic sync leaves the reminder alone", bool(unfinished()), unfinished())
    size = w.run("playlists.py", "songs").get("songs", {}).get("songs", [{}])[0]
    check("songs come with their size", size.get("bytes") == (w.lib / size.get("path", "x")).stat().st_size if size.get("path") else False, size)


@test
def sync_on_simulated_cards():
    for kind in ("exfat", "fat32"):
        w = World()
        w.card = image(kind)
        for i in (1, 2, 3):
            flac(w.lib / f"Björk/Début/0{i}.flac", f"Sång {i}", "Björk", "Début", i, 300 + 90 * i)
        (w.lib / "Björk/Début/cover.jpg").write_bytes(jpeg("red", 200))
        w.run("playlists.py", "save", req={"format": "q2-pod", "name": "Mix", "paths": ["Björk/Début/01.flac", "Björk/Début/03.flac"]})
        p = w.plan()["plan"]
        check(f"{kind}: the check finds the songs and the playlist", p["new"] == 3 and len(p["playlists"]) == 1 and p["fits"], p)
        s = w.sync()["synced"]
        check(f"{kind}: they're copied", s["new"] == 3 and s["playlists"] == 1 and not s["problems"] and not s["stopped"], s)
        same = all(any(p.read_bytes() == x.read_bytes() for x in w.card.rglob("*.flac") if x.name[0] != ".") for p in w.lib.rglob("*.flac"))
        check(f"{kind}: the copies are identical", same)
        m = (w.card / "_explaylist_data/Mix.m3u")
        rows = [l for l in m.read_text().splitlines() if l[0] != "#"]
        check(f"{kind}: the playlist's songs are where it says", len(rows) == 2 and all((m.parent / r).is_file() for r in rows), rows)
        check(f"{kind}: no hidden files are left", not [p for p in w.card.rglob("*") if p.name.startswith(("._", ".daptmp")) and p.parent != w.card])
        p = w.plan()["plan"]
        check(f"{kind}: a second check has nothing to do", not (p["new"] or p["updated"] or p["extras"] or p["playlists"] or p["remove"]), p)
        f = FLAC(w.lib / "Björk/Début/02.flac")
        f["title"] = ["Changed"]
        f.save()
        later(w.lib / "Björk/Début/02.flac")
        s = w.sync()["synced"]
        check(f"{kind}: an edited song is updated", s["updated"] == 1 and s["new"] == 0 and not s["problems"], s)
        s = w.sync(remove=True, picks=[], playlists=False, agreed=9)["synced"]
        check(f"{kind}: Remove takes the app's own copies off", s["removed"] == 3 and not [p for p in w.card.rglob("*.flac") if p.name[0] != "."], s)


@test
def player_profiles():
    everyone = json.loads((ENGINE / "players.json").read_text(encoding="utf-8"))
    makers = [p["maker"] for p in everyone]
    check("players of one maker are together", all(m == makers[i - 1] or m not in makers[:i] for i, m in enumerate(makers)), makers)
    ids, firms = [p["id"] for p in everyone], [f["id"] for p in everyone for f in p["playlists"]]
    check("no two players or firmwares share an ID", len(set(ids)) == len(ids) and len(set(firms)) == len(firms), firms)
    w = World()
    w.card = image("fat32")
    flac(w.lib / "Band/Album/01.flac", "One", "Band", "Album", 1, 440)
    w.run("playlists.py", "save", req={"format": "m1-plus-stock", "name": "Mix", "paths": ["Band/Album/01.flac"]})
    s = w.sync(firmware="m1-plus-stock")["synced"]
    m = w.card / "_explaylist_data/Mix.m3u"
    check("a Shanling touch player's playlist is copied to the folder it imports from", s["playlists"] == 1 and m.is_file() and not s["problems"], s)
    rows = [l for l in m.read_text(encoding="utf-8").splitlines() if l[0] != "#"]
    check("with paths that start at A:", len(rows) == 1 and rows[0].startswith("A:\\") and (w.card / rows[0][3:].replace("\\", "/")).is_file(), rows)


@test
def android_with_poweramp():
    w = World()
    w.card = image("fat32")
    for i in (1, 2):
        flac(w.lib / f"Sigur Rós/Ágætis/0{i}.flac", f"Lag {i}", "Sigur Rós", "Ágætis", i, 300 + 90 * i)
    flac(w.card / "Android/data/some.app/files/ping.flac", "Ping")
    (w.card / "LOST.DIR").mkdir()
    w.run("playlists.py", "save", req={"format": "poweramp", "name": "Kvöld", "paths": ["Sigur Rós/Ágætis/02.flac", "Sigur Rós/Ágætis/01.flac"]})
    check("the playlist is saved as Poweramp writes its own", (w.lib / "Playlists/Kvöld.m3u8").is_file(), list(w.lib.glob("Playlists/*")))
    s = w.sync(firmware="poweramp")["synced"]
    check("songs and playlist are copied", s["new"] == 2 and s["playlists"] == 1 and not s["problems"], s)
    m = w.card / "Playlists/Kvöld.m3u8"
    rows = [l for l in m.read_text(encoding="utf-8").splitlines() if l[0] != "#"]
    check("the playlist's songs are where it says", len(rows) == 2 and all((m.parent / r).is_file() for r in rows), rows)
    p = w.plan(firmware="poweramp")["plan"]
    check("the data of other apps isn't counted as music", p["total"] == 2 and p["other"] == 0, p)
    check("a second check has nothing to do", not (p["new"] or p["updated"] or p["playlists"]), p)
    big = w.lib / "Sigur Rós/Ágætis/cover.jpg"
    big.write_bytes(jpeg("blue", 1500))
    a = next(json.loads(l) for l in subprocess.run([sys.executable, "-B", str(ENGINE / "daptimizer.py"), str(w.lib), "--size", "720", "--offline", "--app", "scan"], env=w.env(), capture_output=True, text=True).stdout.splitlines() if '"album"' in l)
    check("covers are fitted to 720 px", any("720" in c[1] for c in a["changes"]) or any(c[0] == "cover" for c in a["changes"]), a["changes"])


@test
def organize_music_from_different_places():
    w = World()
    old, more, new = w.dir / "home/Music", w.dir / "home/Downloads", w.dir / "home/All my music"
    flac(old / "Rips/x1.flac", "One", "Band", "First", 1, 300)
    flac(old / "Rips/x2.flac", "Two", "Band", "First", 2, 400)
    (old / "Rips/folder.jpg").write_bytes(jpeg("green", 300))
    (old / "Rips/x1.lrc").write_text("[00:01.00]la")
    flac(more / "One again.flac", "One", "Band", "First", 1, 300)  # the same song twice
    flac(more / "hits/One.flac", "One", "Band", "Greatest Hits", 7, 300)  # on another album, so it stays
    for i, a in enumerate(("Ann", "Bob", "Cy"), 1):  # a compilation with no album artist
        flac(more / f"mix/{i}.flac", f"Tune {i}", a, "Summer Mix", i, 500 + 50 * i)
        f = FLAC(more / f"mix/{i}.flac"); del f["albumartist"]; f.save()
    audio(more / "loose/take 3.wav", 700, 40)
    audio(more / "loose/click.wav", 900, 1)  # a sound effect
    audio(more / "Some.app/Contents/alert.wav", 900, 40)
    flac(more / "node_modules/x/song.flac", "Not mine")
    flac(more / "partial/a.flac", "Half", "Zed", "Zed")
    (more / "partial/b.flac.part").write_bytes(b"x")
    before = {p: (p.read_bytes(), p.stat().st_mtime) for d in (old, more) for p in d.rglob("*") if p.is_file()}
    ask = {"places": [str(old), str(more), str(more)]}
    r = w.run("organize.py", "look", req=ask, folder=new)["looked"]
    names = {(a["by"], a["album"]): a for a in r["albums"]}
    check("it finds each album once", set(names) == {("Band", "First"), ("Band", "Greatest Hits"), ("Various Artists", "Summer Mix"), ("Unknown Artist", "loose")}, list(names))
    check("the second copy of a song is left out", r["twice"] == 1 and len(names["Band", "First"]["songs"]) == 2, r)
    check("songs without tags are kept apart", names["Unknown Artist", "loose"]["tagged"] is False and len(names["Unknown Artist", "loose"]["songs"]) == 1, names)
    check("sound effects and unfinished downloads are left out", r["skipped"] == {"short": 1, "unfinished": 1}, r["skipped"])
    check("looking makes nothing", not new.exists())
    want = [[s[0], a["by"], a["album"]] for a in r["albums"] for s in a["songs"]]
    g = w.run("organize.py", "gather", req={"songs": want}, folder=new)["gathered"]
    made = sorted(p.relative_to(new).as_posix() for p in new.rglob("*") if p.is_file())
    check("everything lands in Artist/Album", g["new"] == 7 and not g["problems"] and made == ["Band/First/01 One.flac", "Band/First/01 One.lrc", "Band/First/02 Two.flac", "Band/First/cover.jpg",
          "Band/Greatest Hits/07 One.flac", "Unknown Artist/loose/take 3.wav", "Various Artists/Summer Mix/01 Tune 1.flac", "Various Artists/Summer Mix/02 Tune 2.flac", "Various Artists/Summer Mix/03 Tune 3.flac"], (g, made))
    check("the copies are identical", (new / "Band/First/02 Two.flac").read_bytes() == before[old / "Rips/x2.flac"][0])
    same = lambda: {p: (p.read_bytes(), p.stat().st_mtime) for d in (old, more) for p in d.rglob("*") if p.is_file()} == before
    check("the originals are untouched", same())
    r = w.run("organize.py", "look", req=ask, folder=new)["looked"]
    check("a second look has nothing to add", not r["new"] and r["have"] == 8, r)
    g = w.run("organize.py", "gather", req={"songs": want}, folder=new)["gathered"]
    check("asking twice copies nothing twice", g["new"] == 0, g)
    f = FLAC(new / "Band/First/02 Two.flac"); f["title"] = ["Edited"]; f.save(); later(new / "Band/First/02 Two.flac")
    u = w.run("organize.py", "places", folder=new)["places"]["undo"]
    check("the run can be undone", u and u["files"] == 9, u)
    u = w.run("organize.py", "undo", folder=new)["ungathered"]
    left = sorted(p.relative_to(new).as_posix() for p in new.rglob("*") if p.is_file())
    check("undo removes the copies but keeps one that was edited", u == {"type": "ungathered", "gone": 8, "kept": 1} and left == ["Band/First/02 Two.flac"], (u, left))
    check("the originals are still untouched", same())


@test
def organize_never_removes_the_only_copy():
    w = World()
    old, new = w.dir / "home/Music", w.dir / "home/All"
    flac(old / "a.flac", "A", track=1)
    os.chflags(old / "a.flac", 2)  # locked in Finder
    r = w.run("organize.py", "look", req={"places": [str(old)]}, folder=new)["looked"]
    g = w.run("organize.py", "gather", req={"songs": [[s[0], a["by"], a["album"]] for a in r["albums"] for s in a["songs"]]}, folder=new)["gathered"]
    copy = new / "Band/Album/01 A.flac"
    check("a locked original gives a copy that isn't locked", g["new"] == 1 and copy.stat().st_flags & 2 == 0 and os.access(copy, os.W_OK), g)
    os.chflags(old / "a.flac", 0)
    (old / "a.flac").unlink()
    u = w.run("organize.py", "undo", folder=new)["ungathered"]
    check("undo keeps a copy whose original is gone", u["kept"] == 1 and copy.is_file(), u)
    w.card = image("exfat")
    r = w.run("organize.py", "look", req={"places": [str(w.card)]}, folder=new)
    check("a player's card is refused", "Sync page" in r.get("error", {}).get("text", ""), r)
    r = w.run("organize.py", "gather", req={"songs": []}, folder=w.dir / "nowhere/at/all")
    check("a missing drive is explained", "Can't find" in r.get("error", {}).get("text", ""), r)


LINUX_TEST = r"""
sys.platform = "linux"
import host
t = Path(sys.argv[1]).resolve() / "fake"
b, by = t / "block", t / "by"
for d in (b, by / "by-label", by / "by-uuid", t / "dev"):
    d.mkdir(parents=True)
for disk, part, removable, kind in (("sdb", "sdb1", "1", ""), ("mmcblk0", "mmcblk0p1", "0", "SD"), ("sda", "sda2", "0", ""), ("loop3", "loop3p1", "1", "")):
    home = t / "devices" / disk
    (home / part).mkdir(parents=True)
    (home / "device").mkdir()
    (home / "device/type").write_text(kind + "\n")
    (home / "removable").write_text(removable + "\n")
    (t / "dev" / part).touch()
    (b / part).symlink_to(home / part)
(by / "by-label" / r"FLAC\x20FILES").symlink_to(t / "dev/sdb1")
(by / "by-uuid/ABCD-1234").symlink_to(t / "dev/sdb1")
tops = {n: t / "media" / n for n in ("FLAC FILES", "SD", "Big", "Img")}
for p in tops.values():
    p.mkdir(parents=True)
rows = (("sdb1", "FLAC FILES", "exfat", "rw,nosuid"), ("mmcblk0p1", "SD", "vfat", "ro"), ("sda2", "Big", "ext4", "rw"), ("loop3p1", "Img", "exfat", "rw"))
line = lambda d, n, fs, o: " ".join([str(t / "dev" / d), str(tops[n]).replace(" ", r"\040"), fs, o, "0", "0"]) + "\n"
(t / "mounts").write_text("".join(line(*r) for r in rows) + "tmpfs /tmp tmpfs rw 0 0\n")
host._MOUNTS, host._BLOCK, host._BY, real = str(t / "mounts"), b, by, host.PLACES
broad = [host.too_broad(Path(x)) for x in ("/", "/media/me", "/usr", "/srv/music")]
host.PLACES = (str(t / "media") + "/",)
print(json.dumps({"mounts": [p.name for p in host.mounts()], **{n: host.drive(p) for n, p in tops.items()}, "none": host.drive("/nope"), "broad": broad,
                  "player": [host.may_be_player(tops["SD"]), host.may_be_player(Path("/"))], "computer": host.COMPUTER}))
"""


@test
def linux_drives():
    """Runs the Linux section on a Mac, with a made-up copy of what Linux says about drives."""
    w = World()
    out = inside(w, LINUX_TEST, w.dir)
    try:
        r = json.loads(out.splitlines()[-1])
    except Exception:
        return check("it runs", False, out)
    check("it lists the drives", r["mounts"] == ["Big", "FLAC FILES", "Img", "SD"], r["mounts"])
    f = r["FLAC FILES"]
    check("a card reader is a card, with its label and number", f["card"] and f["name"] == "FLAC FILES" and f["id"] == "ABCD-1234" and f["fs"] == "exfat" and f["writable"], f)
    check("a card in a built-in slot too, and a locked one is noticed", r["SD"]["card"] and r["SD"]["fs"] == "msdos" and not r["SD"]["writable"], r["SD"])
    check("a hard drive and a disk image aren't cards", not r["Big"]["card"] and not r["Img"]["card"] and r["Img"]["image"], r)
    check("folders that hold more than music are refused", r["broad"] == [True, True, True, False], r["broad"])
    check("only connected drives can be players", r["player"] == [True, False] and r["none"] is None and r["computer"] == "computer", r)


@test
def cover_choice():
    w = World()
    old, red = jpeg("blue", 300), jpeg("red", 900)
    a = flac(w.lib / "Band/Album/01.flac", "One", loud=.3)
    b = flac(w.lib / "Band/Album/02.flac", "Two", track=2, loud=.3, picture=old)
    (w.lib / "Band/Album/cover.jpg").write_bytes(old)
    c = flac(w.lib / "Other/None/01.flac", "Three", "Other", "None", loud=.3)
    w.optimize()
    before = {p: p.read_bytes() for p in (a, b, c, w.lib / "Band/Album/cover.jpg")}
    none = next(x for x in w.scan()["albums"] if x["album"] == "None")
    check("an album without a cover says so", none["nocover"] and "Choose one yourself" in str(none["warnings"]), none)
    time.sleep(1.1)
    pic = w.dir / "mine.jpg"
    pic.write_bytes(red)
    r = w.run("daptimizer.py", "--app", "cover", req={"songs": [str(a), str(b)], "file": str(pic)})
    front = lambda p: FLAC(p).pictures[0]
    check("both songs get the chosen cover", r["done"]["changed"] == 2 and front(a).data == front(b).data and len(FLAC(b).pictures) == 1, r)
    im = Image.open(io.BytesIO(front(a).data))
    check("sized for the player", im.size == (320, 320) and im.getpixel((5, 5))[0] > 200, im.size)
    check("the folder's picture too, and the full one is kept", (w.lib / "Band/Album/cover.jpg").read_bytes() == front(a).data and any(p.read_bytes() == red for p in (w.lib / "Band/Album/Artwork").iterdir()))
    s = w.scan()["albums"]
    check("nothing is left to do, and it stays the cover", not next(x for x in s if x["album"] == "Album")["changes"], s)
    big = next(x for x in w.scan("--size", "720")["albums"] if x["album"] == "Album")
    check("a bigger screen gets a sharper one from the full picture", any("720" in x[1] for x in big["changes"]), big)
    w.run("daptimizer.py", "--app", "undo")
    check("undo puts the old covers back", front(b).data == old and not FLAC(a).pictures or front(a).data == old, "")
    check("and the folder's", (w.lib / "Band/Album/cover.jpg").read_bytes() == before[w.lib / "Band/Album/cover.jpg"] and not (w.lib / "Band/Album/Artwork").exists())
    png = io.BytesIO()
    Image.new("RGBA", (500, 400), (0, 255, 0, 255)).save(png, "PNG")
    pic.write_bytes(png.getvalue())
    w.run("daptimizer.py", "--app", "cover", req={"songs": [str(c)], "file": str(pic)})
    check("a PNG becomes a JPEG", front(c).mime == "image/jpeg" and Image.open(io.BytesIO(front(c).data)).format == "JPEG" and (w.lib / "Other/None/folder.jpg").exists())
    check("the album is ready", next(x for x in w.scan()["albums"] if x["album"] == "None")["changes"] == [], w.scan()["albums"])
    now = c.read_bytes()
    pic.write_text("not a picture")
    r = w.run("daptimizer.py", "--app", "cover", req={"songs": [str(c)], "file": str(pic)})
    check("a file that isn't a picture is refused", "isn't a picture" in r["error"]["text"] and c.read_bytes() == now, r)
    r = w.run("daptimizer.py", "--app", "cover", req={"songs": [str(c)], "url": "file:///etc/hosts"})
    check("only web addresses are fetched", "error" in r and c.read_bytes() == now, r)
    outside = flac(w.dir / "outside.flac", "No")
    r = w.run("daptimizer.py", "--app", "cover", req={"songs": [str(outside)], "file": str(pic)})
    check("songs outside the library are refused", "not in your music library" in r["error"]["text"], r)


@test
def cover_search_choices():
    w = World()
    flac(w.lib / "The Game/Doctors/01.flac", "One", "The Game", "Doctor's Advocate", loud=.3)
    out = inside(w, """
import types, io, urllib.error, daptimizer as q
from PIL import Image
b = io.BytesIO(); Image.new("RGB", (300, 300), "red").save(b, "JPEG")
def fetch(url):
    if "itunes.apple" in url: return json.dumps({"results": [{"artistName": "Someone", "collectionName": "Else", "artworkUrl100": "https://x/e/100x100bb.jpg"}, {"artistName": "The Game", "collectionName": "Doctor's Advocate", "artworkUrl100": "https://x/d/100x100bb.jpg"}]}).encode()
    if "deezer" in url: raise urllib.error.HTTPError(url, 403, "Forbidden", {}, None)
    return b.getvalue()
q.fetch, q.JSON = fetch, True
r = Path(sys.argv[1]).parent / "r.json"
r.write_text(json.dumps({"artist": "The Game", "album": "Doctor's Advocate"}))
q.app_covers(r)
opt = types.SimpleNamespace(size=320, feat="off", tidy=False, relevel=False, offline=False, no_covers=False, no_artist=False, no_volume=False, hidden={})
q.app_scan(Path(sys.argv[1]), opt)
""", w.lib)
    e = [json.loads(x) for x in out.splitlines() if x.startswith("{")]
    c = [x for x in e if x["type"] == "cover"]
    check("choices come with a small copy, the right album first", len(c) == 2 and c[0]["album"] == "Doctor's Advocate" and Path(c[0]["thumb"]).exists() and "1200x1200" in c[0]["url"], out)
    check("it says which site didn't answer", e and next(x for x in e if x["type"] == "covers")["failed"] == ["Deezer"], out)
    a = next((x for x in e if x["type"] == "album"), {})
    check("an album that only needs a found cover isn't shown as ready", any(x[1] == "Add this cover" and len(x) == 3 for x in a.get("changes", [])) and a["thumb"], a)


@test
def combining_discs():
    w = World()
    top = w.lib / "Cypress Hill/Skull & Bones"
    one = [flac(top / f"CD1 - Skull/0{i}.flac", f"S{i}", "Cypress Hill", "Skull & Bones (1)", i, 300 + 50 * i, discnumber="1/2", disctotal="2") for i in (1, 2, 3)]
    two = [flac(top / f"CD2 - Bones/0{i}.flac", f"B{i}", "Cypress Hill", "Skull & Bones (2)", i, 600 + 50 * i, loud=.1, discnumber="2/2") for i in (1, 2)]
    flac(w.lib / "Weezer/Weezer/01.flac", "W", "Weezer", "Weezer (1994)", 1)
    w.optimize()
    s = {x["album"]: x for x in w.scan()["albums"]}
    a, b = s["Skull & Bones (1)"], s["Skull & Bones (2)"]
    check("two discs with their own names are noticed", a["apart"] == {"title": "Skull & Bones", "ids": [a["id"], b["id"]]} == b["apart"], a)
    check("other albums aren't", s["Weezer (1994)"]["apart"] is None)
    time.sleep(1.1)
    req = {"discs": [a["songs"], b["songs"]], "title": "Skull & Bones", "artist": "Cypress Hill", "one": True}
    r = w.run("daptimizer.py", "--app", "combine", req=req)
    tags = [(FLAC(p)["album"][0], FLAC(p)["discnumber"][0], FLAC(p)["tracknumber"][0], FLAC(p).get("disctotal")) for p in one + two]
    check("one album, one disc, numbered straight through", tags == [("Skull & Bones", "1", str(i), None) for i in range(1, 6)], tags)
    s = [x for x in w.scan()["albums"] if x["artist"] == "Cypress Hill"]
    check("it shows as one album with one disc", len(s) == 1 and s[0]["discs"] == 1 and s[0]["tracks"] == 5 and s[0]["apart"] is None, s)
    check("its volume needs leveling as one album", any(c[0] == "volume" for c in s[0]["changes"]), s)
    w.run("daptimizer.py", "--app", "undo")
    check("undo splits it again", [FLAC(p)["album"][0] for p in one + two] == ["Skull & Bones (1)"] * 3 + ["Skull & Bones (2)"] * 2 and FLAC(two[0])["discnumber"] == ["2/2"] and FLAC(one[0])["disctotal"] == ["2"], tags)
    time.sleep(1.1)
    w.run("daptimizer.py", "--app", "combine", req={**req, "one": False})
    tags = [(FLAC(p)["discnumber"][0], FLAC(p)["tracknumber"][0]) for p in one + two]
    check("or the discs can keep their numbers", tags == [("1", "1"), ("1", "2"), ("1", "3"), ("2", "1"), ("2", "2")], tags)
    s = [x for x in w.scan()["albums"] if x["artist"] == "Cypress Hill"]
    check("still one album", len(s) == 1 and s[0]["discs"] == 2, s)
    time.sleep(1.1)
    w.run("daptimizer.py", "--app", "combine", req={**req, "discs": [s[0]["songs"]]})
    check("an album that is already joined can become one disc", [FLAC(p)["tracknumber"][0] for p in one + two] == ["1", "2", "3", "4", "5"])
    # folders with other names, and other kinds of files
    w = World()
    p1, p2 = w.lib / "X/Live A/1.mp3", w.lib / "X/Live B/1.m4a"
    for p, n in ((p1, 1), (p2, 2)):
        audio(p, 300 * n)
        f = mutagen.File(p, easy=True)
        if f.tags is None:
            f.add_tags()
        f.update({"title": f"T{n}", "artist": "X", "album": f"Live [Disc {n}]", "tracknumber": "1/9", "discnumber": f"{n}/2"})
        f.save()
    m = mutagen.File(p2)
    m["disk"], m["trkn"] = [(2, 2)], [(1, 9)]
    m.save()
    a = w.scan()["albums"]
    check("[Disc 1] and [Disc 2] are noticed", len(a) == 2 and a[0]["apart"] and a[0]["apart"]["title"] == "Live", a)
    w.run("daptimizer.py", "--app", "combine", req={"discs": [[str(p1)], [str(p2)]], "title": "Live", "artist": "X", "one": True})
    m, i = mutagen.File(p2), ID3(p1)
    check("MP3 and M4A get their numbers", m["trkn"] == [(2, 0)] and m["disk"] == [(1, 0)] and str(i["TRCK"]) == "1" and str(i["TPOS"]) == "1" and str(i["TPE2"]) == "X", (m.tags, i))
    check("folders with other names join too", len(w.scan()["albums"]) == 1, w.scan()["albums"])
    w.run("daptimizer.py", "--app", "undo")
    m, i = mutagen.File(p2), ID3(p1)
    check("undo brings their numbers back", m["trkn"] == [(1, 9)] and m["disk"] == [(2, 2)] and str(i["TRCK"]) == "1/9" and "TPE2" not in i and "aART" not in m, (m.tags, i))
    # the same album twice, in two formats
    w = World()
    flac(w.lib / "B/Album FLAC/01.flac", "One"), flac(w.lib / "B/Album 24bit/01.flac", "One")
    check("two copies of one album stay apart", len(w.scan()["albums"]) == 2)


def on_card(w, title):
    """The song on the card with this title, as (path, the file's tags)."""
    return next((p, f) for p in sorted(w.card.rglob("*.flac")) if p.name[0] != "." for f in [FLAC(p)] if f["title"] == [title])


def side(data):
    return max(Image.open(io.BytesIO(data)).size)


def fit(size, feat="off", tidy=False, covers=True):
    return {"covers": covers, "size": size, "feat": feat, "tidy": tidy}


@test
def fitted_to_each_player():
    w = World()
    big, a = jpeg("red", 1400), w.lib / "Björk/Début"
    for i in (1, 2, 3):
        flac(a / f"0{i}.flac", f"Song {i}", "Björk feat. Tricky" if i == 2 else "Björk", "Début", i, 300 + 90 * i)
        f = FLAC(a / f"0{i}.flac")
        f["albumartist"] = ["Björk"]
        p = Picture()
        p.type, p.data, p.mime = 3, big, "image/jpeg"
        f.add_picture(p)
        f.save()
    (a / "cover.jpg").write_bytes(big)
    w.optimize("--size", "720", "--feat", "on")
    before = {p: (p.read_bytes(), p.stat().st_mtime) for p in w.lib.rglob("*") if p.is_file()}
    check("the library holds the largest size", side(FLAC(a / "01.flac").pictures[0].data) == 720)
    q2, echo = fit(320), fit(170, "on", True)
    first, second = image("exfat"), image("fat32")

    made = w.run("sync.py", "covers", req={"sizes": [320, 170]})["covers"]
    store = lambda n: sorted((w.state / f"covers/{n}").glob("*.jpg"))
    check("covers are made ahead for each size", made["failed"] == 0 and store(320) and store(170) and all(side(p.read_bytes()) == n for n in (320, 170) for p in store(n)), made)
    check("songs that share a cover share the saved one", len(store(170)) == 1, store(170))

    w.card = first
    s = w.sync(fit=q2)["synced"]
    check("the first player gets its songs", s["new"] == 3 and not s["problems"], s)
    p, f = on_card(w, "Song 2")
    check("with covers in its size", side(f.pictures[0].data) == 320 and all(side(x.read_bytes()) == 320 for x in w.card.rglob("cover.jpg")), side(f.pictures[0].data))
    check("and the main artist only, with the full name kept", f["artist"] == ["Björk"] and f["fullartist"] == ["Björk feat. Tricky"], dict(f))
    check("the music is the same", f.info.md5_signature == FLAC(a / "02.flac").info.md5_signature and f["replaygain_album_gain"] == FLAC(a / "02.flac")["replaygain_album_gain"])
    w.card = second
    s = w.sync(firmware="echo-pod", fit=echo)["synced"]
    p, f = on_card(w, "Song 2")
    check("the second player gets its own size and names", s["new"] == 3 and side(f.pictures[0].data) == 170 and f["artist"] == ["Björk feat. Tricky"], s)
    check("the library isn't changed", before == {p: (p.read_bytes(), p.stat().st_mtime) for p in w.lib.rglob("*") if p.is_file()})

    nothing = lambda p: not (p["new"] or p["updated"] or p["extras"] or p["remove"])
    for name, card, firm, needs in (("first", first, "q2-pod", q2), ("second", second, "echo-pod", echo), ("first", first, "q2-pod", q2)):
        w.card = card
        p = w.plan(firmware=firm, fit=needs)["plan"]
        check(f"back to the {name} player, nothing is copied again", nothing(p), p)
    cid = next(c["id"] for c in w.run("sync.py", "cards")["cards"]["cards"] if c["connected"])
    log = w.run("sync.py", "log", req={"id": cid})["log"]
    check("the log agrees", log["changed"] == log["new"] == 0 and set(log["states"].values()) == {"on"}, log)
    log = w.run("sync.py", "log", req={"id": cid, "settings": {"firmware": "q2-pod", "fit": fit(240)}})["log"]
    check("a new size shows as waiting", log["changed"] == 3, log)

    for x in store(320):
        x.unlink()
    p = w.plan(fit=fit(320, "on"))["plan"]
    check("showing guests changes only the song that has one", p["updated"] == 1 and p["theirs"] == 0, p)
    s = w.sync(fit=fit(320, "on"))["synced"]
    check("a lost cover is made again", s["updated"] == 1 and len(store(320)) == 1 and side(on_card(w, "Song 2")[1].pictures[0].data) == 320, s)
    s = w.sync(fit=fit(240, "on"))["synced"]
    check("another size updates all of them", s["updated"] == 3 and side(on_card(w, "Song 1")[1].pictures[0].data) == 240, s)
    check("and then it's done", nothing(w.plan(fit=fit(240, "on"))["plan"]))

    w.run("sync.py", "choose", req={"id": cid, "forget": True})
    p = w.plan(fit=fit(240, "on"))["plan"]
    check("a forgotten player's songs are recognized", nothing(p) and p["same"] == 3, p)
    f = FLAC(a / "03.flac")
    f["title"] = ["Song 3 new"]
    f.save()
    later(a / "03.flac")
    p = w.plan(fit=fit(240, "on"))["plan"]
    check("an edited song is still noticed", p["updated"] == 1 or p["new"] == 1, p)
    w.card = second
    p = w.plan(firmware="echo-pod")["plan"]
    check("without a player's needs, plain copies are wanted", p["updated"] >= 3, p)
    check("nothing is left in the temporary folder", not list(Path(tempfile.gettempdir()).glob("daptimizer-*.flac")))


@test
def a_card_from_before_fitting():
    w = World()
    w.card = image("exfat")
    for i in (1, 2):
        flac(w.lib / f"Ann/Mix/0{i}.flac", f"Tune {i}", "Ann feat. Bo", "Mix", i, 300 + 90 * i, by="Ann", picture=jpeg("blue", 900))
    w.optimize("--size", "320", "--feat", "off")
    w.sync()
    store = next((w.state / "cards").glob("*.json"))  # as the app wrote it before songs could be fitted
    m = json.loads(store.read_text())
    m["settings"].pop("fit", None)
    for r in m["log"]["rows"].values():
        r[4] = r[4][:2]
    store.write_text(json.dumps(m))
    log = w.run("sync.py", "log", req={"id": store.stem, "settings": {**m["settings"], "fit": fit(320)}})["log"]
    check("its songs count as up to date", log["changed"] == log["new"] == 0 and len(log["states"]) == 2, log)
    p = w.plan(fit=fit(320))["plan"]
    check("and none are copied again", p["same"] == 2 and not (p["new"] or p["updated"] or p["extras"]), p)


@test
def fitted_in_every_format():
    sys.path.insert(0, str(ENGINE))
    import daptimizer as engine
    w = World()
    w.card = image("exfat")
    flac(w.dir / "x.flac", "Tune", "Ann", "Mix", 1, 440)
    n = 0
    for ext, more in ((".mp3", []), (".m4a", ["-c:a", "aac"]), (".ogg", ["-c:a", "libvorbis"]), (".opus", ["-c:a", "libopus"]), (".wav", []), (".aiff", ["-write_id3v2", "1"]), (".wma", [])):
        d = w.lib / f"Ann/Mix {ext[1:]}"
        d.mkdir(parents=True)
        r = subprocess.run([MAKE, "-v", "error", "-i", str(w.dir / "x.flac"), "-metadata", f"album=Mix {ext[1:]}", *more, str(d / f"01{ext}")], capture_output=True)
        if r.returncode:
            continue
        n += 1
        t = engine.Track(d / f"01{ext}")
        t.set("artist", ["Ann feat. Bo"]), t.set("albumartist", ["Ann"]), t.set_pics([(3, jpeg("green", 900))])
        t.save()
    s = w.sync(firmware="poweramp", fit=fit(200))["synced"]
    check(f"{n} formats are copied", n >= 5 and s["new"] == n and not s["problems"], s)
    for p in sorted(p for p in w.card.rglob("01*") if p.name[0] != "."):
        t = engine.Track(p)
        check(f"{p.suffix[1:]} has the size and artist of the player", side(t.pics()[0][1]) == 200 and t.get("artist") == ["Ann"] and t.get("fullartist") == ["Ann feat. Bo"], (t.get("artist"), t.get("fullartist")))
    p = w.plan(firmware="poweramp", fit=fit(200))["plan"]
    check("a second check has nothing to do", not (p["new"] or p["updated"]), p)


def blank_card(name):
    """A FAT32 card without an ID of its own, as some cameras and players format them."""
    f = TMP / f"{name}.img"
    with open(f, "wb") as o:
        o.truncate(100 * 2 ** 20)
    raw = ["hdiutil", "attach", "-nobrowse", "-imagekey", "diskimage-class=CRawDiskImage"]
    dev = subprocess.run([*raw, "-nomount", str(f)], check=True, capture_output=True, text=True).stdout.split()[0]
    subprocess.run(["/sbin/newfs_msdos", "-F", "32", "-v", name, dev.replace("/dev/", "/dev/r")], check=True, capture_output=True)
    subprocess.run(["hdiutil", "detach", "-quiet", dev], check=True)
    with open(f, "r+b") as o:
        for sector in (0, 6):
            o.seek(sector * 512 + 67)
            o.write(bytes(4))
    subprocess.run([*raw, "-quiet", str(f)], check=True)
    p = Path("/Volumes") / name
    assert os.path.ismount(p), p
    mounted.append(p)
    return p


@test
def card_file():
    w = World()
    w.card = image("exfat")
    flac(w.lib / "Band/Album/01.flac", "One")
    see = lambda: w.run("sync.py", "cards")["cards"]["cards"][0]
    put = lambda **more: w.run("sync.py", "tag", req={"card": str(w.card), "id": see()["id"], "dap": "8BD002FE-1111", "name": "Gym Q2", "model": "shanling-q2", "firmware": "q2-pod", **more})
    file = w.card / "DAPtimizer.txt"
    c = see()
    check("a plain card says nothing", c["tag"] is None and c["looks"] is None, c)
    (w.card / ".q2").mkdir()
    check("a Q2's own folder is noticed", see()["looks"] == "shanling-q2", see())
    check("looking writes nothing", not file.exists())
    w.sync()
    check("neither does a sync", not file.exists())
    got = put()
    c = see()
    check("the file says whose card it is", c["tag"] == {"id": "8BD002FE-1111", "name": "Gym Q2", "model": "shanling-q2", "firmware": "q2-pod", "copied": False} and got["tagged"]["tag"] == c["tag"], (got, c))
    check("people can read it", file.read_text().startswith("This card belongs to: Gym Q2\nModel: Shanling Q2\nFirmware: Q2 Pod\n"), file.read_text())
    check("no hidden copy is left beside it", not (w.card / "._DAPtimizer.txt").exists())
    was = file.stat().st_mtime_ns
    later(file)
    now = file.stat().st_mtime_ns
    put()
    check("the same again isn't written", now != was and file.stat().st_mtime_ns == now)
    put(name="Bj\u00f6rk\n ID: x")
    check("a new name is written, on one line", see()["tag"]["name"] == "Bj\u00f6rk ID: x" and see()["tag"]["id"] == "8BD002FE-1111", see())
    p = w.plan()["plan"]
    check("sync leaves it alone", not p["new"] and not p["updated"] and not p["remove"] and not p["extras"], p)
    bad = w.run("sync.py", "tag", req={"card": str(w.card), "id": "another", "dap": "8BD002FE-1111", "name": "X", "model": "shanling-q2", "firmware": "q2-pod"})
    check("a different card in its place isn't written to", "tagged" not in bad and see()["tag"]["name"] != "X", bad)
    file.write_bytes(re.sub(rb"Card: \S+", b"Card: OTHER-CARD", file.read_bytes()))
    check("a file from another card is noticed", see()["tag"]["copied"], see())
    file.write_bytes(b"\xef\xbb\xbf" + file.read_bytes().replace(b"(darwin)", b"(win32)"))
    check("one from another computer isn't taken for that", see()["tag"]["copied"] is False, see())
    songs = sorted(p for p in (w.card / "Music").rglob("*.flac"))
    put(remove=True)
    check("it can be taken off, and nothing else goes", not file.exists() and see()["tag"] is None and songs and all(p.exists() for p in songs))
    for text in (b"my own notes", b"This card belongs to: Me\nID: ../../x", b"\xff\xfe\x00" * 3000):
        file.write_bytes(text)
        a, b = put(), put(remove=True)
        check("somebody else's file with that name is kept", see()["tag"] is None and file.read_bytes() == text and "tagged" not in a and "tagged" not in b, (a, b))


@test
def card_without_an_id():
    w = World()
    w.card = blank_card("DT" + uuid.uuid4().hex[:6].upper())
    flac(w.lib / "Band/Album/01.flac", "One")
    see = lambda: w.run("sync.py", "cards")["cards"]["cards"][0]
    first = see()["id"]
    check("the card really has no ID", not first.strip("0-"), first)
    w.sync()
    got = w.run("sync.py", "tag", req={"card": str(w.card), "id": first, "dap": "8BD002FE-1111", "name": "Gym Q2", "model": "shanling-q2", "firmware": "q2-pod"})
    c = see()
    check("it gets one of its own", c["id"].startswith("own-") and got["tagged"]["id"] == c["id"] and c["tag"]["copied"] is False, (got, c))
    check("and what was synced to it is still known", c["seen"] > 0 and c["settings"], c)
    p = w.plan()["plan"]
    check("so nothing is copied again", p["new"] == 0 and p["updated"] == 0 and p["same"] == 1, p)
    shutil.copy(w.card / "DAPtimizer.txt", w.dir / "copy.txt")
    w.card = image("exfat")
    shutil.copy(w.dir / "copy.txt", w.card / "DAPtimizer.txt")
    c = see()
    check("its file on another card doesn't make it the same card", not c["id"].startswith("own-") and c["tag"]["copied"], c)


@test
def playlists_need_an_import_on_the_q2():
    w = World()
    w.card = image("exfat")
    flac(w.lib / "Band/Album/01.flac", "One")
    check("the app says so after a sync", "Import Playlists" in w.sync()["synced"]["after"])


@test
def several_playlists_together():
    w = World()
    w.card = image("exfat")
    for a in ("Ann", "Bob", "Cat", "Dan"):
        flac(w.lib / f"{a}/Album/01.flac", f"{a} song", a)
    for name, who in (("One", ("Ann", "Bob")), ("Two", ("Bob", "Cat")), ("Three", ("Dan",))):
        w.run("playlists.py", "save", req={"format": "q2-pod", "name": name, "paths": [f"{a}/Album/01.flac" for a in who]})
    s = w.sync(picks=[], playlists=False, only=["_explaylist_data/One.m3u", "_explaylist_data/Two.m3u"])["synced"]
    songs = sorted(p.parent.parent.name for p in w.card.rglob("*.flac"))
    check("two playlists bring all their songs, each once", songs == ["Ann", "Bob", "Cat"] and s["new"] == 3 and s["playlists"] == 2 and not s["problems"], [songs, s])
    check("and no other playlist", sorted(p.name for p in (w.card / "_explaylist_data").glob("[!.]*")) == ["One.m3u", "Two.m3u"])


@test
def formatting_a_card():
    for kind in ("exfat", "fat32"):
        w = World()
        w.card = image(kind)
        flac(w.lib / "Ann/Album/01.flac", "Mine", "Ann")
        w.sync()
        own = w.card / "Own/Album/01.flac"
        own.parent.mkdir(parents=True)
        flac(own, "Only here", "Bob")
        (w.card / "notes.txt").write_text("hello")
        card = w.run("sync.py", "cards")["cards"]["cards"][0]
        w.run("sync.py", "choose", req={"id": card["id"], "settings": {"picks": ["Ann\x01Album"], "firmware": "q2-pod"}})
        ask = {"card": card["path"], "id": card["id"]}
        files = lambda: sorted(p.name for p in w.card.rglob("*") if p.is_file() and p.name[0] != "." and "." not in str(p.relative_to(w.card))[:1])
        before = files()
        r = w.run("sync.py", "contents", req=ask)["contents"]
        check(f"{kind}: it says what would be lost", (r["songs"], r["only"], r["unread"]) == (2, 1, 0) and r["files"] >= 1 and files() == before, r)
        e = w.run("sync.py", "erase", req={**ask, "id": "another", "mark": r["mark"]})
        check(f"{kind}: another card is never erased", "erased" not in e and "nothing was erased" in e["error"]["text"] and files() == before, e)
        (w.card / "new.txt").write_text("just added")
        e = w.run("sync.py", "erase", req={**ask, "mark": r["mark"]})
        check(f"{kind}: nothing is erased when files changed since", "erased" not in e and "changed since" in e["error"]["text"] and (w.card / "new.txt").exists() and own.exists(), e)
        r = w.run("sync.py", "contents", req=ask)["contents"]
        with open(own, "rb") as f:
            f.read(9)
            e = w.run("sync.py", "erase", req={**ask, "mark": r["mark"]})
        check(f"{kind}: nothing is erased while a file is open", "erased" not in e and "still using it" in e["error"]["text"] and own.exists(), e)
        swap = f"import sys; sys.path.insert(0, {str(ENGINE)!r}); import host; from pathlib import Path; host.erase(Path({str(w.card)!r}), {card['fs']!r}, 'X', 'the card from before')"
        said = subprocess.run([sys.executable, "-B", "-c", swap], capture_output=True, text=True).stderr
        check(f"{kind}: a card that took the place of the first isn't erased", "isn't the card you were asked about" in said and own.exists(), said[-300:])
        e = w.run("sync.py", "erase", req={**ask, "mark": r["mark"]})
        check(f"{kind}: formatting empties it", e.get("erased", {}).get("path") == str(w.card) and files() == [], e)
        now = w.run("sync.py", "cards")["cards"]["cards"]
        check(f"{kind}: it keeps its format, name and settings", len(now) == 1 and (now[0]["fs"], now[0]["name"], now[0]["id"]) == (card["fs"], card["name"], e["erased"]["id"]) and now[0]["settings"]["picks"] == ["Ann\x01Album"] and not now[0]["seen"], now)
        check(f"{kind}: the library isn't changed", (w.lib / "Ann/Album/01.flac").exists())
        s = w.sync()["synced"]
        check(f"{kind}: and it can be synced again", s["new"] == 1 and not s["problems"], s)
        e = w.run("sync.py", "contents", req={"card": str(w.lib), "id": card["id"]})
        check(f"{kind}: a folder or another drive is refused", "contents" not in e and "nothing was erased" in e["error"]["text"], e)


@test
def playlists_bring_all_their_songs():
    w = World()
    w.card = image("exfat")
    for a in ("Ann", "Bob", "Cat"):
        flac(w.lib / f"{a}/Album/01.flac", f"{a} song", a)
    save = lambda name, *who: w.run("playlists.py", "save", req={"format": "q2-pod", "name": name, "paths": [f"{a}/Album/01.flac" for a in who], "replace": True})
    songs = lambda: sorted(p.parent.parent.name for p in w.card.rglob("*.flac"))
    save("Mix", "Ann", "Bob")
    ann = {"picks": ["Ann\x01Album"]}
    w.sync(**ann, playlists=False)
    check("with Copy my playlists off, only what's ticked is copied", songs() == ["Ann"], songs())
    w.sync(**ann)
    check("with it on, a playlist's songs come along from albums that aren't ticked", songs() == ["Ann", "Bob"], songs())
    lines = [l for l in (w.card / "_explaylist_data/Mix.m3u").read_text().splitlines() if l and l[0] != "#"]
    check("and the playlist on the player has them all", len(lines) == 2 and all((w.card / "_explaylist_data" / l).is_file() for l in lines), lines)
    card = w.run("sync.py", "cards")["cards"]["cards"][0]
    log = lambda **k: w.run("sync.py", "log", req={"id": card["id"], "settings": {"firmware": "q2-pod", "playlists": True, **ann, **k}})["log"]
    check("nothing is waiting then", log()["synced"] == {"Mix": "on"} and not log()["lists"] and log()["new"] == 0, log())
    p = w.plan(**ann, remove=True)["plan"]
    check("Remove what I no longer sync leaves them there", p["remove"] == 0, p)
    next(p for p in w.card.rglob("*.flac") if p.parent.parent.name == "Bob").unlink()
    w.plan(**ann)
    check("a playlist that misses songs on the player isn't called up to date", log()["synced"] == {"Mix": "changed"} and log()["lists"] == ["Mix"] and log()["new"] == 1 and log()["why"]["Mix"].startswith("1 of its songs isn't"), log())
    w.sync(**ann)
    check("the next sync brings the missing one", songs() == ["Ann", "Bob"] and log()["synced"] == {"Mix": "on"} and not log()["why"], log())


@test
def playlists_on_a_neo_with_hydos():
    w = World()
    w.card = image("exfat")
    flac(w.lib / "Band/Album/01.flac", "One")
    w.run("playlists.py", "save", req={"format": "neo-ce", "name": "Mix", "paths": ["Band/Album/01.flac"], "replace": True})
    w.sync(firmware="neo-ce")
    card = w.run("sync.py", "cards")["cards"]["cards"][0]
    log = w.run("sync.py", "log", req={"id": card["id"], "settings": {"firmware": "neo-hydos", "playlists": True}})["log"]
    check("playlists from Community Edition count for Hydos too", log["synced"] == {"Mix": "on"} and not log["lists"] and not log["why"], log)
    p = w.plan(firmware="neo-hydos")["plan"]
    check("so there's nothing to copy again", p["new"] + p["updated"] + len(p["playlists"]) == 0, p)
    (w.card / "Playlists/Mix.m3u").unlink()
    w.sync(firmware="neo-hydos")
    lines = [l for l in (w.card / "Playlists/Mix.m3u").read_text().splitlines() if l and l[0] != "#"]
    check("and Hydos gets its own", len(lines) == 1 and (w.card / "Playlists" / lines[0]).is_file(), lines)
    w.sync(firmware="neo-os")
    lines = [l for l in (w.card / "Playlists/Mix.m3u8").read_text().splitlines() if l and l[0] != "#"]
    check("Neo-OS gets the kind of file it reads", len(lines) == 1 and (w.card / "Playlists" / lines[0]).is_file(), lines)


@test
def edit_details_of_songs():
    w = World()
    a = flac(w.lib / "Band/Album/01.flac", "One", "Band", "Album", 1, date="1999", originaldate="1998-03-02", genre="Rock")
    b = flac(w.lib / "Band/Album/02.flac", "Two", "Band", "Album", 2, tone=500)
    before = {p: p.read_bytes() for p in (a, b)}
    edit = lambda songs, preview=False, **want: w.run("daptimizer.py", "--app", "edit", req={"songs": [str(x) for x in songs], "set": want, "preview": preview})
    r = edit([a, b], True, year="2001", genre="Jazz", artist="Band")["edits"]
    check("the preview lists what changes, and only that", [x["changes"] for x in r["songs"]] == [[["Year", "1998-03-02", "2001"], ["Genre", "Rock", "Jazz"]], [["Year", "", "2001"], ["Genre", "", "Jazz"]]], r)
    check("the preview changes nothing", all(p.read_bytes() == d for p, d in before.items()))
    check("nothing to do is said", edit([a], True, title="One")["edits"]["songs"] == [])
    d = edit([a, b], year="2001", genre="Jazz")["done"]
    fa, fb = FLAC(a), FLAC(b)
    check("both songs get the details", d["changed"] == 2 and fa["date"] == fb["date"] == ["2001"] and fa["genre"] == fb["genre"] == ["Jazz"] and fa["title"] == ["One"], d)
    shown = w.run("playlists.py", "tags", req=[str(a)])["tags"]["songs"][0]
    check("the new year is the one the app shows", dict(shown["tags"])["Year"] == "2001", shown["tags"])
    w.run("daptimizer.py", "--app", "undo")
    fa = FLAC(a)
    check("undo puts everything back", fa["date"] == ["1999"] and fa["originaldate"] == ["1998-03-02"] and fa["genre"] == ["Rock"] and "genre" not in FLAC(b), dict(fa.tags))
    check("one song gets a title and numbers", edit([a], title="New", track="7", disc="2")["done"]["changed"] == 1 and (FLAC(a)["title"], FLAC(a)["tracknumber"], FLAC(a)["discnumber"]) == (["New"], ["7"], ["2"]))
    f = FLAC(a)
    f["title"] = ["Mine"]
    f.save()
    u = w.run("daptimizer.py", "--app", "undo")["undone"]
    check("a title typed in later stays", FLAC(a)["title"] == ["Mine"] and FLAC(a)["tracknumber"] == ["1"] and "title" in str(u), u)
    for want, why in (({"title": " "}, "an empty title"), ({"track": "x"}, "a track that isn't a number"), ({"year": "99"}, "a short year"), ({}, "no change")):
        check(f"{why} is refused", "error" in edit([a], **want))
    check("one title for several songs is refused", "error" in edit([a, b], title="Same"))
    other = flac(w.dir / "elsewhere/01.flac", "Else")
    check("songs outside the library are refused", "error" in edit([other], genre="Jazz") and "genre" not in FLAC(other))


@test
def edit_every_kind_of_file():
    w = World()
    songs = []
    for ext in (".mp3", ".flac", ".m4a", ".wav", ".aiff", ".ogg", ".opus", ".wma"):
        p = w.lib / f"Band/Album {ext[1:]}/01{ext}"
        try:
            audio(p)
        except subprocess.CalledProcessError:  # this ffmpeg can't write it
            p.unlink(missing_ok=True)
            continue
        songs.append(str(p))
    want = {"artist": "Band", "album": "Record", "albumartist": "The Band", "track": "3", "disc": "2", "year": "1984", "genre": "Pop"}
    d = w.run("daptimizer.py", "--app", "edit", req={"songs": songs, "set": want})["done"]
    check(f"{len(songs)} kinds of files are changed", d["changed"] == len(songs) >= 5 and not d["problems"], d)
    for i, x in enumerate(songs):
        w.run("daptimizer.py", "--app", "edit", req={"songs": [x], "set": {"title": f"Söng {i}"}})
    for s in w.run("playlists.py", "tags", req=songs)["tags"]["songs"]:
        v = dict(s["tags"])
        check(f"{Path(s['path']).suffix}: the app reads them back", (v["Artist"], v["Album"], v["Album artist"], v["Track"], v["Disc"], v["Year"], v["Genre"], v["Title"][:4]) == ("Band", "Record", "The Band", "3", "2", "1984", "Pop", "Söng"), v)
    for _ in songs:
        w.run("daptimizer.py", "--app", "undo")
    w.run("daptimizer.py", "--app", "undo")
    left = w.run("playlists.py", "tags", req=songs)["tags"]["songs"]
    check("and undo takes them all out again", not any(dict(s["tags"]).get(k) for s in left for k in ("Artist", "Album", "Year", "Genre", "Title")), left)


@test
def edit_joins_albums_with_one_volume():
    w = World()
    a, b = flac(w.lib / "Band/A/01.flac", "One", album="A", loud=0.3), flac(w.lib / "Band/A/02.flac", "Two", album="B", track=2, loud=0.05)
    w.optimize()
    check("they start with their own album volumes", FLAC(a)["replaygain_album_gain"] != FLAC(b)["replaygain_album_gain"])
    w.run("daptimizer.py", "--app", "edit", req={"songs": [str(b)], "set": {"album": "A"}})
    check("the album volume is measured again", any(c[0] == "volume" for x in w.scan()["albums"] for c in x["changes"]))
    w.optimize()
    check("and is the same for both", FLAC(a)["replaygain_album_gain"] == FLAC(b)["replaygain_album_gain"])


@test
def import_a_list_without_csv():
    w = World()
    flac(w.lib / "Band/Album/01.flac", "One")
    def match(text):
        f = w.dir / "list.txt"
        f.write_text(text, encoding="utf-8")
        return w.run("playlists.py", "import", "--list", str(f))
    check("a CSV file is refused with a reason", "CSV" in match('"Track Name","Artist Name(s)"\n"One","Band"').get("error", {}).get("text", ""))
    r = match("Band - One\nNobody - Nothing")["matched"]
    check("pasted lines still work", len(r["paths"]) == 1 and len(r["missing"]) == 1, r)
    r = match("Song, Artist - One Name\nBand - One")
    check("a song with a comma isn't taken for one", "matched" in r, r)


@test
def broad_genres_for_playlists():
    w = World()
    have = ["Hip-Hop", "Rap", "hip hop", "Jazz Rap", "Jazz", "Jazz Fusion", "Rock/Pop", "Zorp Wave Nine"]
    for i, g in enumerate(have, 1):
        flac(w.lib / f"Band/Album/{i:02}.flac", f"Song {i}", track=i, genre=g)
    flac(w.lib / "Band/Album/09.flac", "Song 9", track=9, genre="Hip-Hop, Boom Bap")
    before = {p: p.read_bytes() for p in w.lib.rglob("*.flac")}
    r = w.run("playlists.py", "songs")["songs"]
    got = {g["name"]: (g["songs"], [(k["name"], k["songs"], k["tags"]) for k in g["kinds"]]) for g in r["genres"]}
    check("Hip-Hop and Rap are one genre, with the kinds under it", got.get("Hip-Hop & Rap") == (5, [("General", 4, ["Hip-Hop", "Rap", "hip hop"]), ("Boom Bap", 1, ["Boom Bap"]), ("Jazz Rap", 1, ["Jazz Rap"])]), got)
    check("Jazz holds Jazz Fusion", got.get("Jazz") == (2, [("General", 1, ["Jazz"]), ("Jazz Fusion", 1, ["Jazz Fusion"])]), got)
    check("a name nobody knows goes under Other, which comes last", list(got)[-1] == "Other" and got["Other"][1] == [("Zorp Wave Nine", 1, ["Zorp Wave Nine"])], got)
    tags = sorted(t for g in r["genres"] for k in g["kinds"] for t in k["tags"])
    check("every genre in the files is in one place, and only one", tags == sorted({t for s in r["songs"] for t in s["genres"]}), tags)
    check("the songs keep their own genres", all(p.read_bytes() == b for p, b in before.items()) and {"Hip-Hop", "Boom Bap"} in [set(s["genres"]) for s in r["songs"]])
    names = {"Folk Rock": "Rock", "Rap Rock": "Rock", "Trip-Hop": "Electronic", "Jazz & Funk": "Jazz", "Acid Jazz": "Jazz", "Psy-Trance": "Electronic", "Eurodance": "Electronic", "R&B": "R&B & Soul", "RnB": "R&B & Soul", "Neo-Soul": "R&B & Soul",
             "Progressive Metal": "Metal", "Alternative": "Rock", "Indie": "Rock", "Blues Rock": "Rock", "Drum & Bass": "Electronic", "Lo-Fi Hip Hop": "Hip-Hop & Rap", "Dancehall": "Reggae", "J-Pop": "Pop", "Children's Music": "Children's", "": "Other", "&": "Other", "\u30b8\u30e3\u30ba": "Other"}
    out = inside(w, f"import genres; print(json.dumps({{n: genres.broad(n) for n in {list(names)!r}}}))")
    check("other names go where they belong", json.loads(out.splitlines()[-1]) == names, [x for x in json.loads(out.splitlines()[-1]).items() if names[x[0]] != x[1]])


@test
def hits_playlists_know_the_hits():
    w = World()
    out = inside(w, """
import urllib.parse, daptimizer as q, playlists as p
T = lambda *rows: [{"title": t, "rank": r, "artist": {"id": 1, "name": "Fifty"}} for t, r in rows]
def fetch(url):
    u = urllib.parse.unquote(url).split("deezer.com/")[1]
    if u.startswith("artist/1/top"): d = T(("Club", 500), ("Pimp", 400), ("Shop", 700), ("Window", 800), ("Baby", 750), ("Money", 600))
    elif u.startswith("search/artist"): d = [{"id": 1, "name": "Fifty"}]
    elif u.startswith("search/playlist"): d = [{"id": 8, "title": "100% Fifty", "user": {"name": "somebody"}}, {"id": 7, "title": "100% Fifty Men", "user": {"name": "Deezer Artist Editor"}}, {"id": 9, "title": "100% Fifty", "user": {"name": "Deezer Artist Editor"}}]
    elif u.startswith("playlist/9/"): d = T(("Shop", 1), ("Club", 1))
    elif u.startswith("search/track"): d = T(("Rare", 900)) if "Rare" in u else []
    else: d = []
    return json.dumps({"data": d}).encode()
q.fetch = fetch
S = lambda t: {"path": t, "title": t, "artist": "Fifty", "by": "Fifty", "album": "", "year": 2003}
songs = [S(t) for t in ("Rare", "Window", "Pimp", "Shop", "Club", "Unheard")]
pop = p.Popularity(); pop.update(songs); d = pop.depths(songs)
old = {k: {x: y for x, y in v.items() if x != "editor"} for k, v in pop.data.items()}
left = pop.missing(songs); pop.data = old
print(json.dumps({"order": sorted((s for s in d if d[s][0] is not None), key=lambda s: d[s][0]), "hits": sorted((s for s in d if d[s][1] is not None), key=lambda s: -d[s][1]), "none": d["Unheard"], "editor": pop.missing(songs) - left}))
""")
    r = json.loads(out.splitlines()[-1]) if out.strip().endswith("}") else {}
    check("Deezer's own order counts, not the rank number", r.get("order") == ["Club", "Shop", "Pimp", "Window", "Rare"] == r.get("hits"), out)
    check("a song Deezer doesn't have gets no place", r.get("none") == [None, None], out)
    check("popularity from an older version is looked up again", r.get("editor", 0) == 6, out)


@test
def songs_a_player_cannot_play():
    w = World()
    w.card = image("exfat")
    flac(w.lib / "Band/Album/01.flac", "One")
    audio(w.lib / "Band/Album/02.aiff")
    big = w.lib / "Band/Album/03.wav"
    subprocess.run([MAKE, "-v", "error", "-y", "-f", "lavfi", "-i", "sine=440:duration=1:sample_rate=384000", "-c:a", "pcm_s32le", str(big)], check=True)
    p = w.plan(firmware="echo-stock")["plan"]
    check("a file type it can't play is named before the sync", [x[0] for x in p["cant"]] == ["Band/Album/02.aiff"] and "AIFF" in p["cant"][0][1] and p["new"] == 2, p)
    check("so is one past the maker's limits", [x[0] for x in p["doubt"]] == ["Band/Album/03.wav"] and "32-bit, 384 kHz" in p["doubt"][0][1], p["doubt"])
    p = w.plan(firmware="q2-stock")["plan"]
    check("the Q2 plays both", p["cant"] == [] and p["doubt"] == [] and p["new"] == 3, p)
    p = w.plan(firmware="neo-stock")["plan"]
    check("nothing is claimed about firmware without known limits", p["doubt"] == [], p)


def update(model="Shanling Q2", version="V139", damage=False, info=True):
    """A made-up Shanling update: a list of checksums and two parts."""
    import hashlib, tarfile
    parts = {"recovery-update/xImage": b"\x27\x05\x19\x56" + bytes(8) + (299_936).to_bytes(4, "big") + os.urandom(299_984), "recovery-update/rootfs.squashfs": b"hsqs" + bytes(36) + (899_000).to_bytes(8, "little") + os.urandom(899_952)}
    says = "\n".join([model, version, *(f"{hashlib.md5(d).hexdigest()}  {n}" for n, d in parts.items())]) + "\n"
    if damage:
        parts["recovery-update/xImage"] = b"?" + parts["recovery-update/xImage"][1:]
    b = io.BytesIO()
    with tarfile.open(fileobj=b, mode="w") as t:
        for n, d in ({"firmware_v20.info": says.encode()} if info else {}).items() | parts.items():
            m = tarfile.TarInfo(n)
            m.size = len(d)
            t.addfile(m, io.BytesIO(d))
    return b.getvalue()


def rockchip(maker="Fosi Audio DAP Neo"):
    d = bytearray(os.urandom(200_000))
    d[16:24], d[504:512] = b"Rockchip", b"RKnanoFW"
    d[1000:1000 + 2 * len(maker)] = maker.encode("utf-16-le")
    c = 0
    for b in d:
        c ^= b << 24
        for _ in range(8):
            c = (c << 1 ^ 0x04C10DB7 if c & 0x80000000 else c << 1) & 0xFFFFFFFF
    return bytes(d) + c.to_bytes(4, "little")


@test
def firmware_files():
    import zipfile
    w = World()
    def look(data, name="update.tar", model="shanling-q2", choice="q2-stock", now="q2-pod"):
        f = w.dir / name
        f.write_bytes(data)
        return w.run("firmware.py", "check", req={"model": model, "choice": choice, "now": now, "file": str(f)})
    why = lambda r: r.get("error", {}).get("text", "")
    r = look(update())
    check("a Q2 update is taken", r["ready"]["sure"] and r["ready"]["version"] == "V139" and r["ready"]["name"] == "update.tar", r)
    check("an older one keeps its name", look(update(), "update.bin")["ready"]["name"] == "update.bin")
    r = look(update("Shanling M1 Plus"))
    check("one for another player is refused", "ready" not in r and "M1 Plus" in why(r), r)
    r = look(update(damage=True))
    check("so is a damaged one", "ready" not in r and "damaged" in why(r), r)
    check("one that doesn't say its player isn't called sure", look(update(info=False))["ready"]["sure"] is False)
    check("other files are refused", all("ready" not in look(x) for x in (b"hello", b"", os.urandom(5000), update()[:700])))
    z = io.BytesIO()
    with zipfile.ZipFile(z, "w") as t:
        t.writestr("Q2 V1.39/update.tar", update())
        t.writestr("__MACOSX/Q2 V1.39/update.tar", b"x")
    check("a zip is opened", look(z.getvalue(), "Q2.zip")["ready"]["name"] == "update.tar")
    neo = dict(model="fosi-dap-neo", choice="neo-stock", now="neo-stock")
    r = look(rockchip(), "DP3_V161.IMG", **neo)
    check("Fosi's own keeps its name", r["ready"]["name"] == "DP3_V161.IMG" and r["ready"]["version"] == "1.6.1" and r["ready"]["sure"], r)
    r = look(rockchip("Another player   "), "x.img", **neo)
    check("a file for the same chip isn't called sure, and gets the name the player looks for", r["ready"]["sure"] is False and r["ready"]["name"] == "RKNANOFW.IMG", r)
    bad = bytearray(rockchip())
    bad[5000] ^= 1
    check("a damaged one is refused", "damaged" in why(look(bytes(bad), "x.img", **neo)))
    check("a Q2 update is refused for the DAP Neo", "ready" not in look(update(), "x.img", **neo))
    check("a firmware that can't be replaced this way says so", "kanofw" in why(look(rockchip(), "x.img", **{**neo, "now": "neo-kano"})))


@test
def newest_firmware_on_github():
    """Neo-OS names its file after its version, so the newest release is asked which file it has."""
    import hashlib
    w = World()
    code = """import json, sys
sys.path.insert(0, sys.argv[1])
import firmware as f
q, case = f.q, json.loads(sys.argv[2])
data = open(case["file"], "rb").read()
def fetch(url):
    if case["down"]: raise OSError("rate limit")
    return json.dumps({"assets": [{"name": n, "browser_download_url": case["at"] + n, "digest": "sha256:" + case["sha"]} for n in case["names"]]}).encode()
q.fetch, f.download = fetch, lambda url, name: (print(json.dumps({"type": "asked", "url": url})), (data, "9.9"))[1]
q.JSON = True
try: f.get({"model": "fosi-dap-neo", "choice": "neo-os", "now": case["now"]})
except q.Halt as x: q.emit(type="error", text=str(x))
"""
    f = w.dir / "neo.img"
    f.write_bytes(rockchip())
    sha, home = hashlib.sha256(f.read_bytes()).hexdigest(), "https://github.com/Carbon-66/Neo-OS/releases/download/v9.9/"
    def get(**k):
        case = {"file": str(f), "down": False, "at": home, "sha": sha, "names": ["DP3_V210.IMG", "source.zip"], "now": "neo-stock", **k}
        out = subprocess.run([sys.executable, "-B", "-c", code, str(ENGINE), json.dumps(case)], capture_output=True, text=True, env=w.env())
        return {e["type"]: e for e in map(json.loads, out.stdout.splitlines())} or out.stderr
    r = get()
    check("a newer file with another name is found and keeps its name", r["asked"]["url"] == home + "DP3_V210.IMG" and r["ready"]["name"] == "DP3_V210.IMG" and r["ready"]["version"] == "9.9" and r["ready"]["sure"], r)
    r = get(sha="0" * 64)
    check("one that doesn't match GitHub's checksum isn't kept", "ready" not in r and "checksum" in r["error"]["text"], r)
    usual = "https://github.com/Carbon-66/Neo-OS/releases/latest/download/DP3_V200.IMG"
    check("when GitHub doesn't answer, the usual address is used", (r := get(down=True))["asked"]["url"] == usual and r["ready"]["name"] == "DP3_V200.IMG", r)
    check("an address outside the project isn't followed", get(at="https://example.com/")["asked"]["url"] == usual)
    r = get(now="neo-hydos")
    check("over Hydos, Fosi's own has to go on first", "asked" not in r and "Fosi's own" in r["error"]["text"], r)


@test
def firmware_on_a_card():
    w = World()
    w.card = image("fat32", "300m")
    (w.card / "song.flac").write_bytes(b"music")
    names = lambda: {p.name for p in w.card.iterdir()}
    had = names()  # macOS may have put a hidden file beside the song
    q2 = {"model": "shanling-q2", "choice": "q2-stock", "now": "q2-stock"}
    f = w.dir / "update.tar"
    f.write_bytes(update())
    got = w.run("firmware.py", "check", req={**q2, "file": str(f)})["ready"]
    check("getting it ready writes nothing to the card", names() == had, names() ^ had)
    d = w.run("firmware.py", "drives", req=q2)["drives"]["drives"]
    check("the card is offered", [x["path"] for x in d] == [str(w.card)], d)
    ask = {**q2, "file": got["path"], "sha": got["sha"], "card": str(w.card), "id": d[0]["id"]}
    put = lambda **more: w.run("firmware.py", "put", req={**ask, **more})
    r = put()
    check("it's copied whole, with the steps to install it", (w.card / "update.tar").read_bytes() == f.read_bytes() and "TF card update" in r["copied"]["steps"], r)
    check("nothing is left behind", names() == had | {"update.tar", "recovery-update"}, names() ^ had)
    import tarfile
    with tarfile.open(f) as t:
        check("the unpacked update is there for the buttons, whole", r["copied"]["buttons"] and all((w.card / n).read_bytes() == t.extractfile(n).read() for n in ("recovery-update/xImage", "recovery-update/rootfs.squashfs")))
    (w.card / "update.tar").rename(w.card / "update.bin")
    r = put()
    check("an older update there is replaced, so the player can't take the wrong one", "copied" in r and names() == had | {"update.tar", "recovery-update"} and (w.card / "song.flac").read_bytes() == b"music", r)
    (w.card / "update.tar").rename(w.card / "update.bin")
    (w.card / "recovery-update/mine.txt").write_text("x")
    r = put()
    check("a folder with other files in it is left alone", "other files" in r.get("error", {}).get("text", "") and (w.card / "recovery-update/mine.txt").exists() and (w.card / "update.bin").exists(), r)
    (w.card / "recovery-update/mine.txt").unlink()
    check("until they're gone", "copied" in put() and not (w.card / "update.bin").exists() and (w.card / "update.tar").exists())
    check("it goes over Q2 Pod the same way", "copied" in put(choice="q2-stock", now="q2-pod"))
    check("a different card in its place isn't written to", "copied" not in put(id="another"))
    check("a file that changed isn't copied", "copied" not in put(sha="0" * 64))
    check("only a checked file is copied", "copied" not in put(file=str(f)))
    (w.card / "update.tar").unlink()
    shutil.rmtree(w.card / "recovery-update", ignore_errors=True)
    w.run("sync.py", "tag", req={"card": str(w.card), "id": d[0]["id"], "dap": "8BD002FE-1111", "name": "Gym", "model": "echo-mini", "firmware": "echo-stock"})
    r = put()
    check("another player's card is refused", "Echo Mini" in r.get("error", {}).get("text", "") and not (w.card / "update.tar").exists(), r)


@test
def firmware_waits_its_turn():
    """Plugging a player in can start a sync, so Flash waits for that one."""
    w = World()
    w.card = image("fat32", "300m")
    f = w.dir / "update.tar"
    f.write_bytes(update(info=False))
    q2 = {"model": "shanling-q2", "choice": "q2-pod", "now": "q2-stock"}
    got = w.run("firmware.py", "check", req={**q2, "file": str(f)})["ready"]
    d = w.run("firmware.py", "drives", req=q2)["drives"]["drives"][0]
    hold = subprocess.Popen([sys.executable, "-c", "import sys, time; sys.path.insert(0, sys.argv[1]); import daptimizer as q; q.only_one(); print('on', flush=True); time.sleep(3)", str(ENGINE)], stdout=subprocess.PIPE, env=w.env())
    hold.stdout.readline()
    r = w.run("firmware.py", "put", req={**q2, "file": got["path"], "sha": got["sha"], "card": str(w.card), "id": d["id"]})
    hold.wait()
    check("it copies once the sync is done", "copied" in r and (w.card / "update.tar").exists(), r)
    check("an update without its list is left to the player's menu", r["copied"]["buttons"] is False and not (w.card / "recovery-update").exists() and "TF card update" in r["copied"]["steps"], r)


@test
def firmware_inside_the_player():
    w = World()
    player = image("fat32")
    os.environ["DAPTIMIZER_TEST_PLAYER"] = str(player)
    try:
        neo = {"model": "fosi-dap-neo", "choice": "neo-stock", "now": "neo-stock"}
        f = w.dir / "DP3_V161.IMG"
        f.write_bytes(rockchip())
        got = w.run("firmware.py", "check", req={**neo, "file": str(f)})["ready"]
        d = w.run("firmware.py", "drives", req=neo)["drives"]["drives"]
        check("the player's own drive is offered", [x["path"] for x in d] == [str(player)], d)
        r = w.run("firmware.py", "put", req={**neo, "file": got["path"], "sha": got["sha"], "card": str(player), "id": d[0]["id"]})
        check("the firmware goes there", (player / "DP3_V161.IMG").read_bytes() == f.read_bytes() and "memory card out" in r["copied"]["steps"], r)
        (player / "my disk.img").write_bytes(b"mine")
        (player / "._my disk.img").write_bytes(b"what a Mac adds")
        more = {**neo, "file": got["path"], "sha": got["sha"], "card": str(player), "id": d[0]["id"]}
        r = w.run("firmware.py", "put", req=more)
        check("an .img may be something else, so it's asked about", r.get("there", {}).get("files") == ["DP3_V161.IMG", "my disk.img"] and (player / "my disk.img").exists(), r)
        r = w.run("firmware.py", "put", req={**more, "replace": r["there"]["files"]})
        check("and replaced after a yes", "copied" in r and not (player / "my disk.img").exists(), r)
        check("over Hydos it goes on the card instead", w.run("firmware.py", "drives", req={**neo, "now": "neo-hydos"})["drives"]["drives"] == [])
        check("and over Neo-OS too", w.run("firmware.py", "drives", req={**neo, "now": "neo-os"})["drives"]["drives"] == [])
        check("Neo-OS goes in the player itself over Fosi's own", [x["path"] for x in w.run("firmware.py", "drives", req={**neo, "choice": "neo-os"})["drives"]["drives"]] == [str(player)])
    finally:
        del os.environ["DAPTIMIZER_TEST_PLAYER"]


@test
def album_still_downloading_stays_on_the_player():
    w = World(); w.card = image("exfat")
    for i in (1, 2): flac(w.lib / f"Band/Album/0{i}.flac", f"Song {i}", track=i)
    flac(w.lib / "Ann/Other/01.flac", "Else", "Ann", "Other")
    w.sync()
    (w.lib / "Band/Album/03.flac.part").write_bytes(b"x")
    p = w.plan(remove=True)["plan"]
    check("a folder that's still downloading isn't taken off the player", p["remove"] == 0, p["removed"])
    card = json.loads(next((w.state / "cards").glob("*.json")).read_text())
    l = w.run("sync.py", "log", req={"id": next((w.state / "cards").glob("*.json")).stem, "settings": {**card["settings"], "remove": True}})["log"]
    check("nor does the log say so", l["leaving"] == 0, l)

@test
def names_that_are_not_text():
    w = World()
    if sys.platform == "darwin":
        return  # macOS drives only take proper text
    flac(w.lib / "Band/Album/01.flac", "Song")
    os.rename(os.fsencode(w.lib / "Band/Album/01.flac"), os.fsencode(w.lib / "Band/Album") + b"/caf\xe9.flac")
    flac(w.lib / "Band/Other/01.flac", "Fine", album="Other")
    s, l = w.scan(), w.run("playlists.py", "songs")
    check("the scan leaves out the file and says so", len(s["albums"]) == 1 and len(s["scanned"]["skipped"]) == 1, s)
    check("the other songs can go in playlists", len(l["songs"]["songs"]) == 1, l)

@test
def cover_search_without_internet():
    w = World()
    out = inside(w, """
import types, urllib.error, daptimizer as q
asked = []
def fetch(url):
    asked.append(url); raise urllib.error.URLError(TimeoutError("timed out"))
q.fetch = fetch
for n in "First", "Second", "Third": q.search_cover("Band", n)
print("asked", len(asked))
""", w.lib)
    check("a site that doesn't answer isn't asked for every album", "asked 2" in out, out)


@test
def second_scan_reads_only_what_changed():
    w = World()
    for i in (1, 2, 3):
        flac(w.lib / f"Band/Album/0{i}.flac", f"Song {i}", track=i, picture=jpeg("navy", 320))
    (w.lib / "Band/Album/cover.jpg").write_bytes(jpeg("navy", 320))
    w.optimize()
    first, again = w.scan(), w.scan()
    check("a second scan says the same", first["albums"] == again["albums"] and first["scanned"] == again["scanned"], (first, again))
    code = """
import daptimizer as q
read = []
real = q.Track.__init__
def init(self, path): read.append(Path(path).name); real(self, path)
q.Track.__init__ = init
sys.argv = ["x", sys.argv[1], "--app", "scan", "--offline"]
q.os._exit = lambda n: None
q.main()
print("read", sorted(read))
"""
    check("and opens no songs", "read []" in inside(w, code, w.lib))
    f = FLAC(w.lib / "Band/Album/02.flac"); size = os.path.getsize(f.filename)
    f["artist"] = "Bond"; f.save()
    out = inside(w, code, w.lib)
    check("a song of the same size with other tags is read again", os.path.getsize(f.filename) == size and "read ['02.flac']" in out, out[-300:])
    f["artist"] = "Band feat. Ann"; f.save()
    check("and its change is found", any(c[0] == "artist" for c in w.scan()["albums"][0]["changes"]))
    (w.lib / "Band/Album/cover.jpg").write_bytes(jpeg("red", 900))
    check("so is a larger folder image", any(c[0] == "cover" for c in w.scan()["albums"][0]["changes"]))


def main():
    print("Engine:", ENGINE)
    try:
        for f in CHECKS:
            name = f.__name__.replace("_", " ")
            if ONLY and not any(x in name for x in ONLY):
                continue
            print("\n" + name)
            try:
                f()
            except Exception as x:
                import traceback
                check("it ran to the end", False, traceback.format_exc()[-500:])
    finally:
        for p in list(mounted):
            detach(p)
        shutil.rmtree(TMP, ignore_errors=True)
    bad = results.count(False)
    print(f"\n{len(results) - bad} passed, {bad} failed.")
    return bool(bad)


if __name__ == "__main__":
    sys.exit(main())
