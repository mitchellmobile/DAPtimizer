#!/usr/bin/env python3
"""Copies music from the library to a player's card, in folders and playlists the player can read.

The app runs it as: sync.py LIBRARY cards | plan | sync | find | bring | covers | tag  --list REQUEST.json   (one JSON object per line on stdout)
A request can say how to fit the songs to the player (see fit.py). Without that they are copied as they are.
"find" and "bring" go the other way: they list and copy songs from a card that aren't in the library, and only read the card.
"tag" writes, updates or removes one small text file on the card that says which DAP it belongs to.
Otherwise the library is only read. On the card it adds songs, updates songs whose copy is out of date, and writes playlists.
It removes a song only when asked to, and only if this app copied it there and it hasn't changed since.
"""
import argparse, collections, hashlib, json, os, posixpath, re, shutil, sys, threading, time, uuid
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import daptimizer as q
import fit
import playlists as pl
from daptimizer import host

CARDS = q.STATE / "cards"
SYSTEM = {"system volume information", "$recycle.bin", "lost.dir", "found.000"}
STUB = b"\x00\x05\x16\x07"  # how macOS's hidden "._" files start
GONE = "The card was disconnected, so it stopped. Songs already copied are fine. Connect it again to pick up where it left off."
LIBRARY_GONE = "The drive your music library is on was disconnected, so it stopped. Songs already copied are fine. Connect it again to pick up where it left off."
BIGGEST_FAT = 2 ** 32 - 1
TAG = "DAPtimizer.txt"  # says whose card it is
fold = lambda s: q.unicodedata.normalize("NFC", s).casefold()


# ---------- cards ----------
def mount_of(p):
    p = host.full(p)
    while not os.path.ismount(p):
        p = p.parent
    return p


def read_card(path, library):
    """What the app needs to know about a connected drive, or None if it isn't a player or a memory card."""
    d = host.drive(path)
    if not d:
        return None
    try:
        marks = q.PLAYER_FILES & set(os.listdir(path))
    except Exception:
        return None
    test = os.environ.get("DAPTIMIZER_TEST_CARD") == str(path)
    if os.environ.get("DAPTIMIZER_TEST_CARD") and not test:
        return None  # a test never sees a real player
    if d["fs"] not in ("exfat", "msdos") or mount_of(library) == Path(path):
        return None  # these players only read exFAT and FAT32, so other drives are never offered
    if not (test or (not d["image"] and (marks or d["card"]))):
        return None
    free, total, block = host.space(path)
    me, tag = re.sub(r"[^\w-]", "_", d["id"]), read_tag(path)
    blank = bool(NO_ID.fullmatch(me))
    if tag:
        own, system = tag.pop("card"), tag.pop("system")
        if blank and own.startswith("own-") and own.endswith(f"-{total}"):
            me, blank = own, False
        # the file came along with everything else from another card
        tag["copied"] = blank or (own != me if own.startswith("own-") or system == sys.platform else False)
    looks = next((p["id"] for p in pl.players() if set(p.get("marks", [])) & marks), None)
    return {"id": me, "name": d["name"], "path": str(path), "fs": d["fs"],
            "free": free, "total": total, "block": block,
            "locked": not d["writable"], "drive": d["id"], "tag": tag, "looks": looks}


# ---------- whose card it is ----------
NO_ID = re.compile(r"0{8}-0{4}-0{4}-0{4}-0{12}|0{8}-\d+|0{4}-0{4}")  # what a card without an ID of its own says
one_line = lambda s, n=80: " ".join("".join(c if c.isprintable() else " " for c in str(s)).split())[:n].strip()


def read_tag(root):
    """What the file on the card says, or None if there is none or it isn't this app's. Anyone can edit it, so nothing in it is trusted to be right."""
    try:
        with open(Path(root) / TAG, "rb") as f:
            text = f.read(4096).decode("utf-8-sig", "replace")
    except OSError:
        return None
    said = {}
    for line in text.splitlines():
        k, colon, v = line.partition(":")
        if colon:
            said.setdefault(k.strip().casefold(), one_line(v))
    name, dap = said.get("this card belongs to"), said.get("id", "")
    if not name or not re.fullmatch(r"[\w-]{8,64}", dap, re.A):
        return None
    player = next((p for p in pl.players() if p["name"].casefold() == said.get("model", "").casefold()), None)
    firm = next((f for f in (player or {}).get("playlists", []) if f["name"].casefold() == said.get("firmware", "").casefold()), None)
    m = re.fullmatch(r"([\w-]{1,100}) \((\w{1,20})\)", said.get("card", ""), re.A)
    return {"id": dap, "name": name, "model": player["id"] if player else "", "firmware": firm["id"] if firm else "",
            "card": m[1] if m else "", "system": m[2] if m else ""}


def tag_card(library, req):
    """Writes on the card whose it is, or takes that off again. Touches nothing else there."""
    q.only_one()
    card = read_card(req["card"], library)
    if not card or card["id"] != req["id"]:
        raise q.Halt(GONE)
    path, ours = Path(card["path"]) / TAG, read_tag(card["path"])
    if path.exists() and not ours:
        raise q.Halt(f"There's already another file called {TAG} on {card['name']}, so the app left it alone.")
    if req.get("remove"):
        if ours:
            path.unlink()
            drop_stub(path)
        q.emit(type="tagged", id=card["id"], tag=None)
        return
    player = next(p for p in pl.players() if p["id"] == req["model"])
    firm = next((f for f in player["playlists"] if f["id"] == req.get("firmware")), player["playlists"][0])
    me = card["id"]
    if NO_ID.fullmatch(me):  # this card can't be told from others like it, so it gets an ID
        me = f"own-{uuid.uuid4().hex[:12]}-{card['total']}"
        adopt(card, me)
    text = "\r\n".join([f"This card belongs to: {one_line(req['name'])}", f"Model: {player['name']}", f"Firmware: {firm['name']}", "",
                        "DAPtimizer made this file so it knows which player this card is for.",
                        "Your music doesn't need it. If you delete it, the app uses its own notes or asks you again.", "",
                        f"ID: {req['dap']}", f"Card: {me} ({sys.platform})", ""]).encode()
    try:
        same = path.read_bytes() == text
    except OSError:
        same = False
    if not same:
        put(path, [text], time.time(), True)
    q.emit(type="tagged", id=me, tag={**{k: v for k, v in read_tag(card["path"]).items() if k not in ("card", "system")}, "copied": False})


def adopt(card, me):
    """Moves what the app knows about a card without an ID to its new one, if that was this card."""
    old = CARDS / f"{card['id']}.json"
    log = memory(card)["log"]
    if not old.exists() or (log and (log["name"], log["total"]) != (card["name"], card["total"])):
        return
    old.rename(CARDS / f"{me}.json")
    for n in ("card", "same"):
        f = q.CACHE / f"{n}-{card['id']}.json"
        if f.exists():
            f.replace(q.CACHE / f"{n}-{me}.json")


# ---------- formatting a card ----------
def erasable(library, req):
    """The card to format, if it's the one that was asked for and a memory card or a player. Any other drive is refused, whatever is on it."""
    card = read_card(req["card"], library) if host.mounted(req["card"]) else None
    if not card or card["id"] != req["id"]:
        raise q.Halt("That card isn't connected any more, so nothing was erased.")
    if card["locked"]:
        raise q.Halt("The card is read-only. If it has a small lock switch, slide it off.")
    top = Path(card["path"])
    if os.environ.get("DAPTIMIZER_TEST_CARD") != str(top) and not (host.drive(top) or {}).get("card"):
        raise q.Halt(f"{card['name']} isn't a memory card or another removable drive, so DAPtimizer won't format it. Nothing was erased.")
    if any(mount_of(p) == top for p in (library, Path(__file__).parent, CARDS.parent, q.CACHE) if p.exists()):
        raise q.Halt(f"DAPtimizer or its own files are on {card['name']}, so it can't be formatted. Nothing was erased.")
    return card


def on_card(card):
    """Every file on the card, and a mark that changes when any of them does."""
    there = contents(Path(card["path"]))
    return there, q.sha(json.dumps(sorted(there.values())).encode())


def before_erasing(library, req):
    """What would be lost: only reads the card."""
    card = erasable(library, req)
    q.progress("Looking at the card")
    there, mark = on_card(card)
    songs, files = pl.index(library), memory(card)["files"]
    have = {s["path"] for s in songs}
    known = {fold(r) for r, v in files.items() if len(v) > 3 and v[3] in have and fold(r) in there and there[fold(r)][1] == v[0]}
    music, mine = {k for k in there if is_song(k)}, owned(songs)
    tags = read_there(Path(card["path"]), card, there, known, False)
    q.emit(type="contents", id=card["id"], name=card["name"], fs=card["fs"], total=card["total"], used=card["total"] - card["free"], songs=len(music), files=len(there) - len(music),
           only=sum(not mine(t) for t in tags.values()), unread=len(music) - len(tags) - len(known & music), mark=mark)


def erase(library, req):
    """Formats a card as what it is now. Everything on it is lost, so it has to be the same card with the same files as when the person agreed."""
    q.only_one()
    card = erasable(library, req)
    q.progress(f"Formatting {card['name']}")
    if on_card(card)[1] != req["mark"]:
        raise q.Halt("The files on the card have changed since you looked, so nothing was erased. Try again.")
    name = re.sub(r"[^A-Za-z0-9 _-]", "", card["name"])[:11].strip()
    if not name or name.upper() in ("NO NAME", "UNTITLED"):
        name = "MUSIC"
    m = memory(card)
    try:
        top = host.erase(Path(card["path"]), card["fs"], name.upper() if card["fs"] == "msdos" else name, card["drive"])
    except OSError as x:
        raise q.Halt(f"The card couldn't be formatted. {x}")
    new = read_card(top, library)
    if not new:
        raise q.Halt("The card was formatted, but not as exFAT or FAT32, which the player needs. Format it again.")
    (CARDS / f"{card['id']}.json").unlink(missing_ok=True)  # nothing it says is on the card any more
    for n in ("card", "same"):
        (q.CACHE / f"{n}-{card['id']}.json").unlink(missing_ok=True)
    if m["settings"]:
        remember(new, {"settings": m["settings"], "files": {}, "log": None, "unfinished": None})
    q.emit(type="erased", id=new["id"], name=new["name"], path=new["path"])


def cards(library):
    out = []
    for p in host.mounts():
        if c := read_card(p, library):
            m = memory(c)
            out.append({**c, "connected": True, "unfinished": left_over(m), "settings": m["settings"], "seen": (m["log"] or {}).get("seen", 0)})
    here = {c["id"] for c in out}
    for f in sorted(CARDS.glob("*.json")) if CARDS.is_dir() else []:  # players that aren't plugged in
        log = memory({"id": f.stem})["log"]
        if log and f.stem not in here:
            out.append({"id": f.stem, "name": log["name"], "path": "", "fs": log["fs"], "free": log["free"], "total": log["total"], "block": 0, "locked": False,
                        "connected": False, "unfinished": left_over(memory({"id": f.stem})), "settings": memory({"id": f.stem})["settings"], "seen": log["seen"]})
    return out


def left_over(m):
    """What a sync that was cut short still had to do, for the app to offer to finish it."""
    u = m["unfinished"]
    return u and {k: u[k] for k in ("left", "only", "firmware")}


def memory(card):
    """What this app copied to the card before: {path on the card: [size, time, time of the original, the original, how it was fitted]}."""
    try:
        m = json.loads((CARDS / f"{card['id']}.json").read_text(encoding="utf-8"))
        return {"settings": m["settings"], "files": m["files"], "log": m.get("log"), "unfinished": m.get("unfinished")}
    except Exception:
        return {"settings": None, "files": {}, "log": None, "unfinished": None}


def remember(card, m):
    q.write_file(CARDS / f"{card['id']}.json", json.dumps(m, ensure_ascii=False).encode())


def contents(root, left=None):
    """Every ordinary file on the card, by its path in one letter case: (real path, size, time).
    `left` collects half-copied files from a card that was pulled out, and hidden "._" files."""
    out, todo = {}, [""]
    while todo:
        rel = todo.pop()
        try:
            entries = list(os.scandir(root / rel))
        except PermissionError:
            continue
        for e in entries:
            if left is not None and (re.fullmatch(r"\.daptmp-[0-9a-f]{8}", e.name) or e.name.startswith("._")):
                left.append((f"{rel}/{e.name}" if rel else e.name, e.stat().st_size))
            if not rel and e.name == TAG:
                continue
            if e.name[0] == "." or e.is_symlink() or fold(e.name) in SYSTEM:
                continue
            if not rel and e.name == "Android" and any(os.path.isdir(f"{e.path}/{n}") for n in ("data", "obb", "media")):
                continue  # where a phone keeps the data of its apps
            name = q.unicodedata.normalize("NFC", e.name)  # macOS lists accents split up, but cards store them whole
            r = f"{rel}/{name}" if rel else name
            if e.is_dir():
                todo.append(r)
            else:
                st = e.stat()
                out[fold(r)] = (r, st.st_size, st.st_mtime)
        if q.STOP.is_set():
            raise q.Halt("Stopped.")
    return out


def follow_clock(files, there, fs):
    """FAT32 stores the time on the wall, so all times on the card move when the computer's time zone or clock changes.
    Files that moved together by the same number of quarter hours haven't been touched, so their new times are noted."""
    if fs != "msdos":
        return
    still, moved = 0, collections.defaultdict(list)
    for r, v in files.items():
        f = there.get(fold(r))
        if f and f[1] == v[0]:
            off = f[2] - v[1]
            quarters = round(off / 900)
            if abs(off) <= 2.1:
                still += 1
            elif quarters and abs(quarters) <= 26 * 4 and abs(off - quarters * 900) <= 2.1:
                moved[quarters].append((v, f[2]))
    for group in moved.values():
        if len(group) > 1 or not still:  # a single file with another time is more likely an edit
            for v, when in group:
                v[1] = when


# ---------- where each song goes ----------
def safe(name, limit=100):
    """A folder or file name every player and card accepts."""
    name = pl.BAD_NAME.sub("_", q.unicodedata.normalize("NFC", name)).strip()
    while len(name.encode("utf-8")) > 2 * limit or len(name) > limit:
        name = name[:-1]
    return host.file_name(name.strip().strip(".").strip() or "_")


def safe_path(rel):
    parts = rel.split("/")
    stem, ext = os.path.splitext(parts[-1])
    return "/".join([safe(p, 120) for p in parts[:-1]] + [safe(stem, 120) + ext])


def read_there(root, card, there, known, keep=True):
    """The songs on the card that this app didn't put there, read once and remembered on the computer."""
    store = q.CACHE / f"card-{card['id']}.json"
    try:
        old = json.loads(store.read_text(encoding="utf-8"))
    except Exception:
        old = {}
    todo = [(k, v) for k, v in there.items() if os.path.splitext(k)[1] in q.KINDS and k not in known]
    new = {}
    for i, (k, (rel, size, when)) in enumerate(todo, 1):
        if i % 10 == 0:
            q.progress("Reading the songs on the card", i, len(todo))
        if q.STOP.is_set():
            if keep:
                q.write_file(store, json.dumps(old | new, ensure_ascii=False).encode())  # carry on from here next time
            raise q.Halt("Stopped.")
        if rel in old and old[rel][0] == [size, when] and (not old[rel][1] or "pics" in old[rel][1]):
            new[rel] = old[rel]
            continue
        try:
            new[rel] = [[size, when], pl.read_song(root / rel, root)]
        except Exception:
            new[rel] = [[size, when], None]
    if keep and new != old:
        q.write_file(store, json.dumps(new, ensure_ascii=False).encode())
    return {fold(r): s for r, (_, s) in new.items() if s}


def same_song(a, b):
    return pl.title_key(a["title"]) == pl.title_key(b["title"]) and pl.artist_key(a["artist"]) == pl.artist_key(b["artist"])


def place(songs, layout, base, there, known, tags):
    """{library path: path on the card}. A song that is already on the card stays where it is."""
    out, taken = {}, set()
    def use(s, k):
        out[s["path"]] = there[k][0]
        taken.add(k)
    songs = sorted(songs, key=lambda s: s["path"])
    ext = lambda p: os.path.splitext(p)[1].lower()
    put_there = {src: k for k, src in known.items()}
    for s in songs:  # copied by this app before
        if s["path"] in put_there:
            use(s, put_there[s["path"]])
    for s in songs:  # in the same folder as in the library
        k = fold(base + s["path"])
        if s["path"] not in out and k not in taken and k in tags and same_song(s, tags[k]):
            use(s, k)
    by = collections.defaultdict(list)
    for k, t in tags.items():
        if k not in taken:
            by[pl.title_key(t["title"]), pl.artist_key(t["artist"]), pl.title_key(t["album"]), ext(k)].append((k, t))
    for s in songs:  # somewhere else on the card
        if s["path"] not in out:
            for k, t in by.get((pl.title_key(s["title"]), pl.artist_key(s["artist"]), pl.title_key(s["album"]), ext(s["path"])), []):
                if k not in taken and abs(t["secs"] - s["secs"]) <= 2:
                    use(s, k)
                    break
    discs = collections.defaultdict(set)
    for s in songs:
        discs[s["by"] or s["artist"], s["album"]].add(s["disc"])
    for s in songs:
        if s["path"] in out:
            continue
        if layout == "same":
            want = base + safe_path(s["path"])
        else:
            who = s["by"] or s["artist"]
            number = f"{s['track']:02d} " if s["track"] else ""
            if number and max(discs[who, s["album"]]) > 1:
                number = f"{s['disc'] or 1}-{number}"
            want = f"Music/{safe(who)}/{safe(s['album'] or 'Unknown Album')}/{number}{safe(s['title'])}{ext(s['path'])}"
        stem, end, n = *os.path.splitext(want), 1
        while fold(want) in taken or fold(want) in there:  # never on top of a different song
            n += 1
            want = f"{stem} ({n}){end}"
        taken.add(fold(want))
        out[s["path"]] = want
    return out


def same_ends(a, b, size):
    """Compares the start and end of two files of one size. Tags and covers live there."""
    with open(a, "rb") as x, open(b, "rb") as y:
        if x.read(4 << 20) != y.read(4 << 20):
            return False
        if size > 5 << 20:
            x.seek(size - (1 << 20)), y.seek(size - (1 << 20))
            return x.read() == y.read()
    return True


def folder_image(library, folder, seen):
    """(its name, [picture, longest side, is it a plain JPEG]) of an album folder's image, or None. `seen` holds what was read before."""
    names = sorted((n for n in os.listdir(library / folder) if n[0] != "." and Path(n).stem.lower() in q.COVER_NAMES and Path(n).suffix.lower() in (".jpg", ".jpeg")),
                   key=lambda n: q.COVER_NAMES.index(Path(n).stem.lower()))
    if not names:
        return None
    p = library / folder / names[0]
    stamp, key = stamp_of(p), str(p)
    if key not in seen or seen[key][0] != stamp:
        data = p.read_bytes()
        seen[key] = [stamp, [q.sha(data), *(q.inspect(data) or (0, False))]]
    return names[0], seen[key][1]


class Seen(dict):
    """The facts about folder images, kept so each is read once."""
    store = q.CACHE / "folder images.json"

    def __init__(self):
        try:
            super().__init__(json.loads(self.store.read_text(encoding="utf-8")))
        except Exception:
            super().__init__()
        self.was = dict(self)

    def keep(self):
        if self != self.was:
            q.write_file(self.store, json.dumps(self, ensure_ascii=False).encode())


# ---------- the plan ----------
def beyond(s, ext, firm):
    """How a song goes past what the player's maker says it plays, or "". Nothing is said about firmware without published limits ("most")."""
    most, rate, bits = firm.get("most"), s.get("rate", 0), s.get("bits", 0)
    if not most:
        return ""
    if ext in (".dsf", ".dff"):
        dsd = round(rate / 44100)
        return f"It's DSD{dsd}, and {firm['name']} firmware is listed as playing up to DSD{most['dsd']}" if dsd > most["dsd"] else ""
    if rate > most["rate"] or bits > most["bits"]:
        khz = lambda n: f"{n / 1000:g} kHz"
        return f"It's {bits}-bit, {khz(rate)}, and {firm['name']} firmware is listed as playing up to {most['bits']}-bit, {khz(most['rate'])}"
    return ""


def make_plan(library, req):
    card = read_card(Path(req["card"]), library) if host.mounted(req["card"]) else None
    if not card:
        raise q.Halt("That card isn't connected any more, or it isn't a player's card.")
    if card["locked"]:
        raise q.Halt("The card is read-only. If it has a small lock switch, slide it off.")
    root, mem = Path(card["path"]), memory(card)
    firm = next((f for p in pl.players() for f in p["playlists"] if f["id"] == req["firmware"]), None)
    if not firm:
        raise q.Halt("Choose the firmware your player runs.")
    everything = pl.index(library)
    if not everything:
        raise q.Halt("There are no songs in your music folder.")
    q.progress("Looking at the card")
    left = []
    there = contents(root, left)
    follow_clock(mem["files"], there, card["fs"])
    half = [r for r, _ in left if ".daptmp-" in r]
    ours_too = {fold(r) for r in mem["files"]} | {fold(d.as_posix()) for r in mem["files"] for d in Path(r).parents}
    stubs = [r for r, _ in left if "._" in r and ".daptmp-" not in r and fold(posixpath.join(os.path.dirname(r), os.path.basename(r)[2:])) in ours_too]
    picks = None if req.get("picks") is None else set(req["picks"])
    only = set(req.get("only") or [])  # just these playlists and their songs; nothing is removed and the player's choices stay
    if only:
        wanted = [l for l in pl.saved(library, everything) if l["file"] in only]
        if not wanted:
            raise q.Halt("That playlist isn't in your music folder any more.")
        inside = {p for l in wanted for p in l["paths"]}
        chosen, req = [s for s in everything if s["path"] in inside], {**req, "playlists": True, "remove": False}
    else:
        listed_songs = list_songs(library, everything, firm, card["fs"], (mem["log"] or {}).get("own")) if req.get("playlists") and picks is not None else set()
        chosen = [s for s in everything if picks is None or pl.album_key(s) in picks or s["path"] in listed_songs]
    songs, skipped, cant, doubt = [], [], [], []
    for s in chosen:
        ext, size = os.path.splitext(s["path"])[1].lower(), os.path.getsize(library / s["path"])
        if ext in firm.get("skip", []):
            cant.append([s["path"], f"{firm['name']} firmware doesn't play {ext[1:].upper()} files"])
        elif card["fs"] == "msdos" and size > BIGGEST_FAT:
            skipped.append([s["path"], "Over 4 GB, which is too big for a FAT32 card"])
        else:
            songs.append(s)
            if why := beyond(s, ext, firm):
                doubt.append([s["path"], why])
    music = {k for k in there if os.path.splitext(k)[1] in q.KINDS}
    at = {b: sum(fold(b + s["path"]) in there for s in everything) for b in ("", "Music/")}
    base = "" if at[""] > at["Music/"] else "Music/"
    layout = req.get("layout") or ("same" if at[base] >= max(1, len(music) * .3) else "clean")
    mine = {fold(r) for r, v in mem["files"].items() if fold(r) in there and there[fold(r)][1] == v[0] and abs(there[fold(r)][2] - v[1]) <= 2.1}
    have = {s["path"] for s in everything}
    known = {fold(r): v[3] for r, v in mem["files"].items() if fold(r) in mine and len(v) > 3 and v[3] in have}
    tags = read_there(root, card, there, known, req.get("log", True))
    every = place(everything, layout, base, there, known, tags)
    where = {s["path"]: every[s["path"]] for s in songs}

    jobs, same, kept, fresh = [], 0, 0, set()
    store = q.CACHE / f"same-{card['id']}.json"  # files already compared, so the next check is quick
    try:
        compared = json.loads(store.read_text(encoding="utf-8"))
    except Exception:
        compared = {}
    needs, how = req.get("fit"), {}
    def fits_already(on_card, song):
        """Whether something this app has no note of is already as this player needs it."""
        if song:
            return fold(on_card) in tags and fit.suits(tags[fold(on_card)], song, needs)
        data = (root / on_card).read_bytes()
        return bool(needs and q.inspect(data)) and not fit.too_big([3, "", *q.inspect(data)], needs)
    def add(src, dest, album, song=None, made=""):
        """`made` says how the file is changed for this player on the way, and is empty when it's copied as it is."""
        nonlocal same, kept
        st, old = os.stat(library / src), there.get(fold(dest))
        how[src] = made
        if old:
            note = mem["files"].get(old[0])
            known = note and note[0] == old[1] and abs(note[1] - old[2]) <= 2.1 and note[2] == st.st_mtime
            stamp, before = [old[1], old[2], st.st_mtime], (note[4] if note and len(note) > 4 else "") if note and note[0] == old[1] and abs(note[1] - old[2]) <= 2.1 else None
            on_time = known or abs(old[2] - st.st_mtime) <= 2.1
            if made or before:  # one of them isn't a plain copy, so their sizes say nothing
                alike = on_time and (before == made if before is not None else fits_already(old[0], song))
            else:
                alike = old[1] == st.st_size and on_time
            if not alike and not made and not before and old[1] == st.st_size:
                if compared.get(old[0], [None])[0] != stamp:
                    compared[old[0]] = [stamp, same_ends(library / src, root / old[0], st.st_size)]
                alike = compared[old[0]][1]
            if alike:
                fresh.add(src)
                same += 1
                return
            if fold(old[0]) not in mine and not req.get("update", True):
                kept += is_song(src)
                return
        jobs.append({"do": "update" if old else "copy", "src": src, "dest": dest, "size": st.st_size, "old": old[1] if old else 0, "album": album, "song": song, "made": made,
                     "theirs": bool(old) and fold(old[0]) not in mine})

    folders = collections.defaultdict(set)
    for i, s in enumerate(songs, 1):
        if i % 5 == 0:
            q.progress("Comparing with the card", i, len(songs))
        if q.STOP.is_set():
            q.write_file(store, json.dumps(compared, ensure_ascii=False).encode())
            raise q.Halt("Stopped.")
        album = f"{s['by'] or s['artist']} - {s['album'] or 'Unknown Album'}"
        add(s["path"], where[s["path"]], album, s, fit.recipe(s, needs))
        folders[os.path.dirname(s["path"])].add(os.path.dirname(where[s["path"]]))
        words = os.path.splitext(s["path"])[0] + ".lrc"  # lyrics
        if (library / words).is_file():
            add(words, os.path.splitext(where[s["path"]])[0] + ".lrc", album)
    if req.get("log", True):
        q.write_file(store, json.dumps(compared, ensure_ascii=False).encode())
    songs_same = sum(fold(d) in there for d in where.values()) - sum(j["do"] == "update" and os.path.splitext(j["src"])[1].lower() in q.KINDS for j in jobs)
    covered = {fold(j["dest"]) for j in jobs}
    seen = Seen()
    for src, dests in sorted(folders.items()):  # the album's folder image, where the folder holds one album
        if len(dests) == 1 and (image := folder_image(library, src, seen)):
            name, facts = image
            dest = f"{next(iter(dests))}/{name if layout == 'same' else 'cover.jpg'}".lstrip("/")
            if fold(dest) not in covered:
                covered.add(fold(dest))
                made = f"{facts[0][:12]} {needs['size']}" if needs and fit.too_big([3, *facts], needs) else ""
                add(f"{src}/{name}".lstrip("/"), there[fold(dest)][0] if fold(dest) in there else dest, None, None, made)
    seen.keep()

    keep = {fold(d) for d in where.values()} | covered | {fold(os.path.splitext(d)[0] + ".lrc") for d in where.values()}
    looked, own = set(), set()  # places of playlists on the card, and which of them hold one that isn't from here
    lists, missed, ours_too = [], {}, set()  # left out: whether the card has an older copy from here
    if req.get("playlists") and firm.get("folder"):
        done = set()
        leaving = mine if req.get("remove") else set()
        on_it = {**{p: d for p, d in every.items() if fold(d) in there and fold(d) not in leaving}, **where}  # songs that stay on the card count too
        by_path = {s["path"]: s for s in everything}
        for l in in_order((l for l in pl.saved(library, everything) if not only or l["file"] in only), firm):
            if fold(l["name"]) in done:
                continue
            done.add(fold(l["name"]))
            dest = list_dest(firm, l["name"])
            looked.add(fold(dest))
            old = there.get(fold(dest))
            dest = old[0] if old else dest
            rows = [(by_path[p], on_it[p]) for p in l["paths"] if p in on_it]
            note = mem["files"].get(dest)
            ours_already = bool(old and note and note[0] == old[1] and abs(note[1] - old[2]) <= 2.1)
            missed[l["name"]] = ours_already  # until it turns out to be there or on its way
            if ours_already or not old:
                keep.add(fold(dest))
            if not rows:
                skipped.append([l["name"], "None of this playlist's songs are on the card or being synced"])
                continue
            if firm.get("max") and len(rows) > firm["max"]:
                skipped.append([l["name"], f"{firm['name']} reads playlists of up to {firm['max']} songs"])
                continue
            if firm.get("folders") and len({os.path.dirname(d) for _, d in rows}) > firm["folders"]:
                skipped.append([l["name"], f"{firm['name']} reads playlists from up to {firm['folders']} folders"])
                continue
            data = pl.m3u(rows, firm)
            if old and (root / dest).read_bytes() == data:
                keep.add(fold(dest))
                del missed[l["name"]]
                continue
            broken = old and not any((root / os.path.normpath(os.path.join(firm["folder"], x))).is_file() for x in entries(root / dest))
            if old and not ours_already and not broken:
                own.add(fold(dest))
                skipped.append([l["name"], "The card has its own playlist with this name, so that one was kept"])
                continue
            del missed[l["name"]]
            if ours_already:
                ours_too.add(l["name"])
            lists.append({"do": "update" if old else "copy", "dest": dest, "data": data, "name": l["name"], "key": list_key(l), "short": len(l["paths"]) + len(l["missing"]) - len(rows), "theirs": bool(old) and not ours_already})

    # the log: what is on the card now, so it can be looked at and changed while the card is away
    info, rows_now = {s["path"]: s for s in everything}, {}
    before = (mem["log"] or {}).get("rows") or {}
    by_dest = {fold(d): src for src, d in every.items() if fold(d) in there}
    for k in music:
        src = by_dest.get(k)
        s = info[src] if src else tags.get(k)
        stamp, old = stamp_of(library / src) + [how[src]] if src in fresh else None, before.get(there[k][0], ())
        if only and stamp is None and len(old) > 4 and old[3] == src:
            stamp = old[4]  # this sync didn't look at the song, so what was known about it stays
        rows_now[there[k][0]] = log_row(s, src, stamp) if s else [os.path.basename(there[k][0]), "", "", None, None]
    changing = {l["name"] for l in lists}
    # a playlist that waits to be updated has an empty key: it's there, but not as it is now
    known = [l for l in reversed(in_order(pl.saved(library, everything), firm)) if not only or l["file"] in only] if req.get("playlists") else []
    listed = {**{l["name"]: list_key(l) for l in known if l["name"] not in changing}, **{n: "" for n in ours_too}}
    if only or not req.get("playlists"):  # the other playlists are as they were, if they're still there
        was = mem["log"] or {}
        still = lambda n: firm.get("folder") and fold(list_dest(firm, n)) in there
        stay = {n: k for n, k in (was.get("lists") or {}).items() if n not in changing and n not in listed and (only or still(n))}
        listed, missed = {**stay, **listed}, {**{n: v for n, v in (was.get("left") or {}).items() if n in stay}, **missed}
    mem["log"] = {"name": card["name"], "fs": card["fs"], "free": card["free"], "total": card["total"], "seen": time.time(), "rows": rows_now, "lists": listed, "left": missed,
                  "own": sorted(own | {d for d in (mem["log"] or {}).get("own") or [] if d not in looked and d in there})} if req.get("log", True) else None

    waiting = still_there(library, mem["files"], have)
    ours = [(r, v) for r, v in mem["files"].items() if fold(r) not in keep and fold(r) in there and not waiting(v)]
    gone = [r for r, v in ours if there[fold(r)][1] == v[0] and abs(there[fold(r)][2] - v[1]) <= 2.1] if req.get("remove") else []
    block = card["block"] or 4096
    room = lambda n: -(-n // block) * block
    grow = sum(room(j["size"]) - (room(j["old"]) if j["old"] else 0) for j in jobs) + sum(room(len(l["data"])) for l in lists)
    spare = max((room(j["size"]) for j in jobs if j["do"] == "update"), default=0)  # the old copy stays until the new one is safe
    freed = sum(room(there[fold(r)][1]) for r in gone) + sum(room(n) for r, n in left if r in half)
    total = len(music | {fold(d) for d in where.values()}) - sum(os.path.splitext(r)[1].lower() in q.KINDS for r in gone)
    limit = firm.get("limit", 0)
    return {"card": card, "root": root, "mem": mem, "firm": firm, "layout": layout, "jobs": jobs, "lists": lists, "gone": gone, "half": half, "stubs": stubs, "skipped": skipped, "cant": cant, "doubt": doubt, "info": info,
            "same": songs_same - kept, "kept": kept, "theirs": [x["dest"] for x in jobs + lists if x["theirs"]], "other": len(music - {fold(d) for d in where.values()} - {fold(r) for r in gone}),
            "grow": grow, "fits": grow + spare + (8 << 20) <= card["free"] + freed, "freed": freed, "spare": spare, "total": total, "over": limit if limit and total > limit else 0}


def entries(path):
    """The lines of a playlist on the card, as paths from its folder where they can be."""
    lines = path.read_text(encoding="utf-8-sig", errors="replace").splitlines()
    out = [l.strip().replace("\\", "/") for l in lines if l.strip() and l[0] != "#"]
    return [f"../{re.sub('^([A-Za-z]:|/mnt/mmc)?/+', '', l)}" if re.match(r"([A-Za-z]:)?/", l) else l for l in out]


def still_there(library, files, have):
    """A test for what the app copied from songs that are in the music folder but can't be used right now: in a folder where a download
    isn't finished, only online, or unreadable. They weren't taken out, so they stay on the player."""
    held = {v[3] for v in files.values() if len(v) > 3 and v[3] and is_song(v[3]) and v[3] not in have and (library / v[3]).exists()}
    folders = {os.path.dirname(p) for p in held}
    return lambda v: len(v) > 3 and bool(v[3]) and (v[3] in held or not is_song(v[3]) and os.path.dirname(v[3]) in folders)


def is_song(path):
    return os.path.splitext(path)[1].lower() in q.KINDS


def stamp_of(path):
    st = os.stat(path)
    return [st.st_size, st.st_mtime]


def up_to_date(noted, now):
    """Notes from before songs were fitted to a player don't say how, because they were all copied as they are."""
    return bool(noted) and (noted if len(noted) > 2 else [*noted, ""]) == now


def log_row(s, src, stamp):
    return [s["title"], s["artist"], pl.album_key(s), src, stamp]


def list_dest(firm, name):
    return f"{firm['folder']}/{safe(name)}.{firm.get('ext', 'm3u')}"


def in_order(lists, firm):
    """Of two playlists with one name, the one saved for this firmware comes first, and it's the one that is synced."""
    return sorted(lists, key=lambda l: os.path.dirname(l["file"]) != firm.get("folder"))


def list_songs(library, everything, firm, fs, own):
    """The songs of the playlists a full sync copies. They go along with the ticked albums, so no playlist lands on a player without its songs.
    Those of a playlist the player can't have don't."""
    if not firm.get("folder"):
        return set()
    can = {s["path"] for s in everything if os.path.splitext(s["path"])[1].lower() not in firm.get("skip", []) and not (fs == "msdos" and s["bytes"] > BIGGEST_FAT)}
    lists, own = {}, {fold(d) for d in own or []}
    for l in in_order(pl.saved(library, everything), firm):
        lists.setdefault(fold(l["name"]), l)
    songs = set()
    for l in lists.values():
        paths = [p for p in l["paths"] if p in can]
        if not (firm.get("max") and len(paths) > firm["max"] or firm.get("folders") and len({os.path.dirname(p) for p in paths}) > firm["folders"] or fold(list_dest(firm, l["name"])) in own):
            songs.update(l["paths"])  # also what can't be copied, so the preview says why
    return songs


def list_key(l):
    return q.sha("\n".join(l["paths"]).encode())


def show_log(library, req):
    """What is on a player, from the last time it was connected, against the library and choices of today."""
    m = memory({"id": re.sub(r"[^\w-]", "_", req["id"])})
    log, opts = m["log"], req.get("settings") or m["settings"] or {}
    if not log:
        q.emit(type="log", seen=0)
        return
    everything = pl.index(library)
    firm = next((f for p in pl.players() for f in p["playlists"] if f["id"] == opts.get("firmware")), {})
    picks = None if opts.get("picks") is None else set(opts["picks"])
    paths = {s["path"] for s in everything}
    needs = req.get("fit", opts.get("fit"))
    on, spare = {}, collections.defaultdict(list)
    for dest, r in log["rows"].items():
        if r[3] in paths:
            on[r[3]] = (dest, r)
        else:  # its file was moved or renamed in the library since
            spare[pl.title_key(r[0]), pl.artist_key(r[1]), r[2], os.path.splitext(dest)[1].lower()].append((dest, r))
    in_lists = list_songs(library, everything, firm, log["fs"], log.get("own"))
    states, used, absent = {}, set(), set()  # absent: songs that aren't on the player but could be
    for s in everything:
        got = on.get(s["path"])
        if not got and (same := spare.get((pl.title_key(s["title"]), pl.artist_key(s["artist"]), pl.album_key(s), os.path.splitext(s["path"])[1].lower()))):
            got = same.pop()
        if got:
            used.add(got[0])
        chosen = picks is None or pl.album_key(s) in picks or opts.get("playlists", True) and s["path"] in in_lists
        if not got:
            if os.path.splitext(s["path"])[1].lower() not in firm.get("skip", []) and not (log["fs"] == "msdos" and s["bytes"] > BIGGEST_FAT):
                absent.add(s["path"])
                if chosen:
                    states[s["path"]] = "new"
        elif got and chosen and not up_to_date(got[1][4], [*stamp_of(library / s["path"]), fit.recipe(s, needs)]) and (opts.get("update", True) or got[0] in m["files"]):
            states[s["path"]] = "changed"
        elif got:
            states[s["path"]] = "leaving" if not chosen and opts.get("remove") and got[0] in m["files"] else "on"
    gone = [d for d in log["rows"] if d not in used]
    held = still_there(library, m["files"], paths)
    leaving = sum(d in m["files"] and not held(m["files"][d]) for d in gone) if opts.get("remove") else 0
    waiting, synced, why, stuck = [], {}, {}, []
    folder_of = lambda p: os.path.dirname(on[p][0] if p in on else p)
    own = {fold(d) for d in log.get("own") or []}
    for name, l in {l["name"]: l for l in reversed(in_order(pl.saved(library, everything), firm))}.items():
        key, there = list_key(l), [p for p in l["paths"] if p in absent or states.get(p) in ("new", "changed", "on")]
        had, left = log["lists"].get(name), log.get("left") or {}
        less = len(absent.intersection(l["paths"]))
        if firm.get("folder") and (had != key or name in left):  # why it can't be synced
            say = f"{firm['name']} reads playlists of up to {firm['max']} songs" if firm.get("max") and len(there) > firm["max"] else \
                f"{firm['name']} reads playlists from up to {firm['folders']} folders" if firm.get("folders") and len({folder_of(p) for p in there}) > firm["folders"] else \
                "The card has its own playlist with this name" if fold(list_dest(firm, name)) in own else \
                "None of its songs are in your library" if not l["paths"] else \
                "None of its songs can go on this player" if not there else ""
            if say:
                why[name] = say
                stuck.append(name)
        elif had is not None and less:
            why[name] = f"{less} of its songs {'is' if less == 1 else 'are'}n't on the player yet"
        if (had != key or less) and opts.get("playlists", True) and firm.get("folder") and name not in stuck:
            waiting.append(name)
        if had is not None and left.get(name, True):  # one that was left out counts only if an older copy is there
            synced[name] = "on" if had == key and name not in left and not less else "changed"
    count = lambda what: sum(v == what for v in states.values())
    q.emit(type="log", seen=log["seen"], name=log["name"], songs=len(log["rows"]), states=states, new=count("new"), changed=count("changed"), leaving=count("leaving") + leaving,
           lists=waiting, synced=synced, why=why, stuck=stuck, others=[[*log["rows"][d][:2], log["rows"][d][2].split("\x01")[-1]] for d in sorted(gone)][:2000])


def set_choices(req):
    """Keeps the choices for a player, also while it isn't connected."""
    card = {"id": re.sub(r"[^\w-]", "_", req["id"])}
    m = memory(card)
    if req.get("forget"):
        (CARDS / f"{card['id']}.json").unlink(missing_ok=True)
    else:
        m["settings"] = req["settings"]
        if not req["settings"].get("log", True):
            m["log"] = None
            for n in ("card", "same"):
                (q.CACHE / f"{n}-{card['id']}.json").unlink(missing_ok=True)
        remember(card, m)
    q.emit(type="kept")


def approved(p, req):
    """Whether this only finishes a sync that was cut short: it replaces and removes nothing the person hadn't agreed to then."""
    u = p["mem"]["unfinished"]
    return bool(u) and u["firmware"] == req.get("firmware") and u["only"] == sorted(req.get("only") or []) and set(p["gone"]) <= set(u["gone"]) and set(p["theirs"]) <= set(u["theirs"])


def show_plan(p, req):
    remember(p["card"], p["mem"])  # only on the computer
    albums = collections.OrderedDict()
    for j in p["jobs"]:
        if j["album"] and is_song(j["src"]):
            a = albums.setdefault(j["album"], [0, 0, 0])
            a[j["do"] == "update"] += 1
            a[2] += j["size"]
    count = lambda do: sum(j["do"] == do and is_song(j["src"]) for j in p["jobs"])
    q.emit(type="plan", approved=approved(p, req), layout=p["layout"], new=count("copy"), updated=count("update"), same=p["same"], other=p["other"], extras=sum(not is_song(j["src"]) for j in p["jobs"]),
           kept=p["kept"], theirs=len(p["theirs"]), replaced=p["theirs"][:1000], remove=len(p["gone"]), removed=p["gone"][:300], playlists=[[l["name"], l["short"]] for l in p["lists"]], bytes=sum(j["size"] for j in p["jobs"]),
           grow=p["grow"], free=p["card"]["free"], freed=p["freed"], short=max(0, p["grow"] + p["spare"] + (8 << 20) - p["card"]["free"] - p["freed"]), fits=p["fits"], total=p["total"], over=p["over"],
           albums=[[k, *v] for k, v in sorted(albums.items(), key=lambda x: x[0].casefold())], skipped=p["skipped"],
           cant=p["cant"], doubt=p["doubt"])


# ---------- copying ----------
class Stopped(Exception):
    pass


class Unreadable(Exception):
    """A file in the library that can't be read, so it isn't mistaken for trouble with the card."""


def from_library(path):
    try:
        yield from read_chunks(path)
    except OSError as x:
        raise Unreadable(x.strerror or str(x)) from x


def library_gone(library, top, x=None):
    """Whether the drive the library is on was disconnected. A drive can fail to read a moment before it's gone from the list."""
    for wait in (0, .5, 1.5) if x is not None and host.drive_gone(x) else (0,):
        time.sleep(wait)
        if not host.mounted(top) or not library.is_dir():
            return True
    return False


def drop_stub(path):
    """Removes the hidden "._" file macOS writes beside a file on a card. Some players crash on them."""
    stub = Path(path).with_name("._" + Path(path).name)
    try:
        with open(stub, "rb") as f:
            if f.read(4) != STUB:
                return 0
        stub.unlink()
        return 1
    except OSError:
        return 0


def put(dest, chunks, when, verify):
    """Writes beside the destination, reads it back from the card, then swaps it in."""
    made = [d for d in [dest.parent, *dest.parent.parents] if not d.exists()]
    dest.parent.mkdir(parents=True, exist_ok=True)
    tmp, h = dest.with_name(f".daptmp-{uuid.uuid4().hex[:8]}"), hashlib.sha1()
    try:
        with open(tmp, "wb") as out:
            for c in chunks:
                if q.STOP.is_set():
                    raise Stopped
                h.update(c)
                out.write(c)
            out.flush()
            os.fsync(out.fileno())
        if verify:
            back = hashlib.sha1()
            for c in host.read_back(tmp, 4 << 20):  # from the card itself, not from memory
                back.update(c)
            if back.digest() != h.digest():
                raise RuntimeError("the copy didn't match the original. The card may be failing")
        os.utime(tmp, (when, when))
        host.replace(tmp, dest)
    finally:
        try:
            host.discard(tmp)
        except OSError:
            pass
        drop_stub(tmp)
        drop_stub(dest)
        for d in made:  # deepest first; a folder that ended up empty goes away again
            try:
                if not os.listdir(d):
                    d.rmdir()
            except OSError:
                pass
            drop_stub(d)


def read_chunks(path):
    with open(path, "rb") as f:
        while c := f.read(4 << 20):
            yield c


def fit_file(src, job, needs):
    """The song in a temporary file, or the folder image itself, as this player needs it."""
    if job["song"]:
        try:
            return fit.fitted(src, job["song"], needs)
        except (OSError, q.Halt):
            raise
        except Exception as x:
            raise RuntimeError(f"couldn't be fitted to your player ({x})") from x
    data = src.read_bytes()
    return fit.cover(src.parent, q.sha(data), (q.inspect(data) or (0,))[0], needs["size"], lambda: data)


def make_covers(library, req):
    """Makes the covers for each size a saved player uses, so syncing doesn't have to."""
    songs, seen, images = pl.index(library), Seen(), {}
    for folder in sorted({os.path.dirname(s["path"]) for s in songs}):
        try:
            if image := folder_image(library, folder, seen):
                images[f"{folder}/{image[0]}".lstrip("/")] = image[1]
        except OSError:
            pass
    seen.keep()
    made, failed = fit.make_covers(library, songs, sorted({int(n) for n in req["sizes"]}), images)
    q.emit(type="covers", made={str(n): c for n, c in made.items()}, failed=failed)


def sync(library, req):
    q.only_one()
    auto = req.get("by_itself")  # started by plugging the player in: only adds songs and updates its own copies
    p = make_plan(library, {**req, "update": False, "remove": False} if auto else req)
    if auto:
        p["lists"] = [l for l in p["lists"] if not l["theirs"]]
        p["theirs"] = [j["dest"] for j in p["jobs"] if j["theirs"]]
    root, mem, files, top = p["root"], p["mem"], p["mem"]["files"], mount_of(library)
    if not p["fits"]:
        raise q.Halt("There isn't enough room on the card. Check the card again to see how much is missing.")
    if len(p["gone"]) > req.get("agreed", 0):
        raise q.Halt("The songs to remove have changed since you checked. Check the card again.")
    if len(p["theirs"]) > req.get("agreed_replace", 0):
        raise q.Halt("The files to replace have changed since you checked. Check the card again.")
    if not req.get("only"):
        mem["settings"] = {k: req.get(k) for k in ("firmware", "layout", "picks", "playlists", "remove", "verify", "update", "log", "auto", "bring", "fit")} | {"layout": p["layout"]}
    to_go = len(p["jobs"]) + len(p["lists"])
    if not auto:  # stays if the card or the computer goes away before the end
        mem["unfinished"] = {"left": to_go, "only": sorted(req.get("only") or []), "firmware": req.get("firmware"), "gone": p["gone"], "theirs": p["theirs"]}
    remember(p["card"], mem)
    done, problems, stopped = collections.Counter(), [], False
    total, sent, begun, last = sum(j["size"] for j in p["jobs"]) or 1, 0, time.time(), 0

    def note(dest, src_time, src=None, src_size=0, made=""):
        st = os.stat(root / dest)
        files[dest] = [st.st_size, st.st_mtime, src_time, src, *([made] if made else [])]
        if mem["log"] and src in p["info"]:
            mem["log"]["rows"][dest] = log_row(p["info"][src], src, [src_size, src_time, made])

    def check(x):
        if not host.mounted(root) or host.drive_gone(x):
            raise q.Halt(GONE) from x
        if q.disk_full(x):
            raise q.Halt("The card is full, so it stopped. Songs already copied are fine.") from x
        if host.drive_locked(x):
            raise q.Halt(f"The card became read-only, so it stopped. {host.REPAIR}") from x

    halted = None
    touched = {p["firm"]["folder"]} if p["firm"].get("folder") else set()
    try:
        for r in p["half"]:
            (root / r).unlink(missing_ok=True)
        for r in p["stubs"]:
            drop_stub(root / os.path.dirname(r) / os.path.basename(r)[2:])
        for r in p["gone"]:
            if q.STOP.is_set():
                raise Stopped
            try:
                (root / r).unlink()
                drop_stub(root / r)
                files.pop(r, None)
                if mem["log"]:
                    mem["log"]["rows"].pop(r, None)
                    for n in [n for n in mem["log"]["lists"] if p["firm"].get("folder") and fold(list_dest(p["firm"], n)) == fold(r)]:
                        del mem["log"]["lists"][n]
                done["removed"] += is_song(r)
                touched.add(os.path.dirname(r))
            except OSError as x:
                check(x)
                problems.append(f"{r}: {x.strerror}")
        for d in sorted({os.path.dirname(r) for r in p["gone"]}, key=len, reverse=True):  # folders left empty
            while d:
                try:
                    for n in os.listdir(root / d):
                        if n.startswith("._"):
                            drop_stub(root / d / n[2:])
                    (root / d).rmdir()
                    drop_stub(root / d)
                except OSError:
                    break
                d = os.path.dirname(d)
        for i, j in enumerate(p["jobs"], 1):
            if q.STOP.is_set():
                raise Stopped
            if time.time() - last > .3 or i == len(p["jobs"]):
                last, rate = time.time(), sent / max(1, time.time() - begun)
                left = (total - sent) / rate if sent > 50 << 20 else 0
                q.progress(f"Copying {i} of {len(p['jobs'])}" + (f", about {max(1, round(left / 60))} min left" if left else ""), sent, total)
            src, mine = library / j["src"], None
            try:
                try:
                    st = os.stat(src)
                    when = st.st_mtime
                    if j["made"]:
                        mine = fit_file(src, j, req["fit"])
                except OSError as x:
                    if q.disk_full(x):
                        raise q.Halt(q.FULL_DISK) from x
                    raise Unreadable(x.strerror or str(x)) from x
                put(root / j["dest"], [mine] if isinstance(mine, bytes) else read_chunks(mine) if mine else from_library(src), when, req.get("verify", True))
                note(j["dest"], when, j["src"], st.st_size, j["made"])
                touched.add(os.path.dirname(j["dest"]))
                if is_song(j["src"]):
                    done[j["do"]] += 1
            except Unreadable as x:
                if library_gone(library, top, x.__cause__):
                    raise q.Halt(LIBRARY_GONE) from x
                if not host.mounted(root):
                    raise q.Halt(GONE) from x
                problems.append(f"{j['src']}: couldn't be read from your library ({x})")
            except (OSError, RuntimeError) as x:
                check(x)
                problems.append(f"{j['src']}: {getattr(x, 'strerror', None) or x}")
            finally:
                if isinstance(mine, Path):
                    host.discard(mine)
            sent += j["size"]
            to_go -= 1
            if i % 25 == 0:
                if not auto:
                    mem["unfinished"]["left"] = to_go
                remember(p["card"], mem)
        for l in p["lists"]:
            if q.STOP.is_set():
                raise Stopped
            try:
                put(root / l["dest"], [l["data"]], time.time() // 2 * 2, True)
                note(l["dest"], 0)
                if mem["log"]:
                    mem["log"]["lists"][l["name"]] = l["key"]
                done["playlists"] += 1
                to_go -= 1
            except (OSError, RuntimeError) as x:
                check(x)
                problems.append(f"{l['name']}: {getattr(x, 'strerror', None) or x}")
        q.progress("Finishing up", 1, 1)
    except Stopped:
        stopped = True
    except q.Halt as x:
        halted = str(x)
        problems.insert(0, halted)
    finally:
        if not auto:
            if halted in (GONE, LIBRARY_GONE):
                mem["unfinished"]["left"] = to_go
            else:
                mem["unfinished"] = None
        if mem["log"]:
            mem["log"]["seen"] = time.time()
            try:
                mem["log"]["free"] = host.space(root)[0] if host.mounted(root) else mem["log"]["free"]
            except OSError:
                pass
        remember(p["card"], mem)
    if host.mounted(root):
        up = {a.as_posix() for d in touched for a in Path(d).parents if a.as_posix() != "."}
        for d in touched | up | {""}:
            try:
                for n in os.listdir(root / d):
                    if n.startswith("._"):
                        done["stubs"] += drop_stub(root / d / n[2:])
                    elif n.startswith(".daptmp-"):  # left when a card was pulled out
                        (root / d / n).unlink()
            except OSError:
                pass
        host.flush()
    q.emit(type="synced", new=done["copy"], updated=done["update"], removed=done["removed"], playlists=done["playlists"], problems=problems,
           held=p["kept"] if auto else 0, stopped=stopped or bool(halted), after=p["firm"].get("after", ""))


# ---------- from a player to the library ----------
def repeats():
    """A test for whether the same song of the same album came by before, for cards that hold it twice."""
    seen = collections.defaultdict(list)
    def again(t):
        k = pl.title_key(t["title"]), pl.artist_key(t["artist"]), fold(pl.album_key(t))
        if any(abs(x["secs"] - t["secs"]) <= 3 and all(not x[n] or not t[n] or x[n] == t[n] for n in ("disc", "track")) for x in seen[k]):
            return True
        seen[k].append(t)
        return False
    return again


def owned(songs):
    """A test for whether a song is in the library already, on any album."""
    have = collections.defaultdict(list)
    for s in songs:
        have[pl.title_key(s["title"]), pl.artist_key(s["artist"])].append(s["secs"])
    return lambda t: any(abs(x - t["secs"]) <= 3 for x in have.get((pl.title_key(t["title"]), pl.artist_key(t["artist"])), []))


def find(library, req):
    """The songs on a card that aren't in the library, by album."""
    card = read_card(Path(req["card"]), library) if host.mounted(req["card"]) else None
    if not card:
        raise q.Halt("That card isn't connected any more, or it isn't a player's card.")
    root, files = Path(card["path"]), memory(card)["files"]
    q.progress("Reading your songs")
    songs = pl.index(library)
    have = {s["path"] for s in songs}
    q.progress("Looking at the card")
    there = contents(root)
    known = {fold(r) for r, v in files.items() if len(v) > 3 and v[3] in have and fold(r) in there and there[fold(r)][1] == v[0]}
    tags, mine = read_there(root, card, there, known, req.get("log", True)), owned(songs)
    albums, music, again, twice = {}, [k for k in there if is_song(k)], repeats(), 0
    for k, t in tags.items():
        if not mine(t):
            if again(t):
                twice += 1
                continue
            a = albums.setdefault(pl.album_key(t), {"by": t["by"] or t["artist"], "album": t["album"], "songs": [], "bytes": 0})
            a["songs"].append([there[k][0], t["title"], t["disc"], t["track"]])
            a["bytes"] += there[k][1]
    for a in albums.values():
        a["songs"].sort(key=lambda s: (s[2], s[3], s[0]))
    new = sum(len(a["songs"]) for a in albums.values())
    q.emit(type="found", albums=sorted(albums.values(), key=lambda a: (fold(a["by"]), fold(a["album"]))), new=new,
           have=len(known) + len(tags) - new - twice, unreadable=len(music) - len(tags) - len(known & set(music)), free=shutil.disk_usage(library).free)


def bring(library, req):
    """Copies the chosen songs from a card into the library, as Artist/Album/01 Title. Nothing there is ever replaced."""
    q.only_one()
    if not host.mounted(req["card"]) or not (card := read_card(Path(req["card"]), library)):
        raise q.Halt("That card isn't connected any more, or it isn't a player's card.")
    root, songs, top = Path(card["path"]), pl.index(library), mount_of(library)
    mine, homes, again = owned(songs), collections.defaultdict(set), repeats()
    for s in songs:
        homes[fold(pl.album_key(s))].add(os.path.dirname(s["path"]))
    todo, problems = [], []
    for rel in req["songs"]:
        src = root / rel
        if ".." in Path(rel).parts or Path(rel).anchor or not is_song(rel) or src.is_symlink():
            raise q.Halt("That song isn't on the card.")
        try:
            t = pl.read_song(src, root)
            if t and not mine(t) and not again(t):
                todo.append((rel, t, src.stat().st_size))
        except Exception as x:
            if not host.mounted(root):
                raise q.Halt("The player was disconnected. Nothing was copied.") from x
            problems.append(f"{rel}: {getattr(x, 'strerror', None) or x}")
    total = sum(n for *_, n in todo)
    if total + (1 << 30) > shutil.disk_usage(library).free:
        raise q.Halt("There isn't enough room for this music on the drive your library is on.")
    discs, where = collections.defaultdict(set), collections.defaultdict(lambda: [set(), set()])
    for _, t, _ in todo:
        discs[pl.album_key(t)].add(t["disc"])
    done, sent, stopped, halted = 0, 0, False, None
    try:
        for i, (rel, t, n) in enumerate(todo, 1):
            q.progress(f"Bringing in {i} of {len(todo)}", sent, total or 1)
            home = homes.get(fold(pl.album_key(t)), set()) - {""}  # songs loose at the top of the library have no folder to share
            folder = next(iter(home)) if len(home) == 1 else f"{safe(t['by'] or t['artist'])}/{safe(t['album'] or 'Unknown Album')}"
            number = f"{t['track']:02d} " if t["track"] else ""
            if number and max(discs[pl.album_key(t)]) > 1:
                number = f"{t['disc'] or 1}-{number}"
            stem, ext, k = f"{folder}/{number}{safe(t['title'])}", os.path.splitext(rel)[1].lower(), 1
            dest = library / (stem + ext)
            while os.path.lexists(dest):
                k += 1
                dest = library / f"{stem} ({k}){ext}"
            try:
                put(dest, read_chunks(root / rel), (root / rel).stat().st_mtime, True)
                done += 1
                words = os.path.splitext(root / rel)[0] + ".lrc"
                if os.path.isfile(words) and not os.path.lexists(dest.with_suffix(".lrc")):
                    put(dest.with_suffix(".lrc"), read_chunks(words), os.stat(words).st_mtime, True)
                where[os.path.dirname(rel)][0].add(dest.parent)
                where[os.path.dirname(rel)][1].add(pl.album_key(t))
            except (OSError, RuntimeError) as x:
                if library_gone(library, top, x):
                    raise q.Halt("The drive your music library is on was disconnected, so it stopped. Songs already copied are fine.") from x
                if not host.mounted(root):
                    raise q.Halt("The player was disconnected, so it stopped. Songs already copied are fine.") from x
                if q.disk_full(x):
                    raise q.Halt("The drive your library is on is full, so it stopped. Songs already copied are fine.") from x
                problems.append(f"{rel}: {getattr(x, 'strerror', None) or x}")
            sent += n
        for src, (dests, keys) in where.items():  # the folder image, where the folder holds one album
            if len(dests) == len(keys) == 1 and src:
                names = sorted((n for n in os.listdir(root / src) if n[0] != "." and Path(n).stem.lower() in q.COVER_NAMES and Path(n).suffix.lower() in q.COVER_EXTS),
                               key=lambda n: q.COVER_NAMES.index(Path(n).stem.lower()))
                d = next(iter(dests))
                if names and not any(Path(n).stem.lower() in q.COVER_NAMES for n in os.listdir(d)):
                    put(d / ("cover" + Path(names[0]).suffix.lower()), read_chunks(root / src / names[0]), (root / src / names[0]).stat().st_mtime, True)
    except Stopped:
        stopped = True
    except q.Halt as x:
        halted = str(x)
        problems.insert(0, halted)
    except OSError as x:
        problems.append(f"A cover couldn't be copied: {x.strerror or x}")
    q.emit(type="brought", new=done, problems=problems, stopped=stopped or bool(halted))


def main():
    a = argparse.ArgumentParser()
    a.add_argument("folder")
    a.add_argument("do", choices=["cards", "plan", "sync", "log", "choose", "find", "bring", "covers", "tag", "contents", "erase"])
    a.add_argument("--list")
    opt = a.parse_args()
    q.JSON = True

    def listen():
        sys.stdin.readline()
        q.STOP.set()

    threading.Thread(target=listen, daemon=True).start()
    library, top, req = None, None, {}
    try:
        library = q.check_library(opt.folder)
        top = mount_of(library)
        if opt.do == "cards":
            q.emit(type="cards", cards=cards(library))
        else:
            req = json.loads(Path(opt.list).read_text(encoding="utf-8"))
            if opt.do == "plan":
                show_plan(make_plan(library, req), req)
            elif opt.do == "sync":
                sync(library, req)
            elif opt.do == "log":
                show_log(library, req)
            elif opt.do == "tag":
                tag_card(library, req)
            elif opt.do in ("contents", "erase"):
                (before_erasing if opt.do == "contents" else erase)(library, req)
            elif opt.do == "covers":
                make_covers(library, req)
            elif opt.do in ("find", "bring"):
                (find if opt.do == "find" else bring)(library, req)
            else:
                set_choices(req)
    except q.Halt as x:
        q.emit(type="error", text=str(x), detail=q.fault(x))
    except OSError as x:
        if library and library_gone(library, top, x):
            text = LIBRARY_GONE
        elif req.get("card") and not host.mounted(req["card"]):
            text = GONE
        elif host.drive_gone(x):
            text = "There was a problem reading the card or the drive your library is on. Check that both are connected and try again."
        else:
            text = f"Something unexpected happened: {x}"
        q.emit(type="error", text=text, detail=q.fault(x))
    except Exception as x:
        q.emit(type="error", text=f"Something unexpected happened: {x}", detail=q.fault(x))
    sys.stdout.flush()
    os._exit(0)


if __name__ == "__main__":
    main()
