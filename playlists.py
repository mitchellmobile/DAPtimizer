"""Playlists for DAPtimizer: an index of the library, how popular each song is, and saving in each player's format.

The app runs it as: playlists.py LIBRARY songs | popularity | import | save   (one JSON object per line on stdout)
It only ever writes playlist files, inside the music library. Songs are not changed.
"""
import argparse, collections, concurrent.futures as cf, json, os, re, sys, threading, time, urllib.parse
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import daptimizer as q
import fit
import genres
from daptimizer import host

TAGS = {"vorbis": {"title": ["title"], "genre": ["genre"], "year": ["originalyear", "originaldate", "date", "year"], "track": ["tracknumber"], "disc": ["discnumber"]},
        "mp4": {"title": ["\xa9nam"], "genre": ["\xa9gen"], "year": ["\xa9day"], "track": ["trkn"], "disc": ["disk"]},
        "id3": {"title": ["TIT2"], "genre": ["TCON"], "year": ["TDOR", "TDRC"], "track": ["TRCK"], "disc": ["TPOS"]},
        "ape": {"title": ["Title"], "genre": ["Genre"], "year": ["Year"], "track": ["Track"], "disc": ["Disc"]},
        "asf": {"title": ["Title"], "genre": ["WM/Genre"], "year": ["WM/Year"], "track": ["WM/TrackNumber"], "disc": ["WM/PartOfSet"]}}
FRESH = 60 * 86400
COLLECTION = re.compile(r"\b(best of|greatest|essentials?|hits|collection|anthology|singles|compilation|soundtrack|now that)\b", re.I)
BAD_NAME = re.compile(r'[\\/:*?"<>|\x00-\x1f]')


# ---------- the library ----------
def tag(t, what):
    for name in TAGS[t.family][what]:
        try:
            v = t.f.tags[name]
        except (KeyError, ValueError):
            continue
        if t.family == "id3":
            v = v.genres if name == "TCON" else v.text
        out = [str(x[0]) if isinstance(x, tuple) else str(x) for x in (v if isinstance(v, (list, tuple)) or t.family == "ape" else [v])]
        if any(x.strip() for x in out):
            return [x.strip() for x in out if x.strip()]
    return []


def number(values):
    m = re.match(r"\d+", values[0]) if values else None
    return int(m[0]) if m else 0


def title_key(title):
    """The same song however it is written. Live versions, remixes and so on stay different."""
    names, numbers, other = q.title_parts(q.FEAT.sub("", title) or title)
    other -= {"feat", "ft", "featuring", "lp", "radio", "edit"}
    return " ".join([*names, *map(str, numbers), *sorted(other)]) or title.casefold().strip()


def artist_key(name):
    return " ".join(w for w in q.words(name) if w not in ("the", "and"))


def read_song(p, library):
    t = q.Track(p)
    first = lambda k: next((v.strip() for v in t.get(k) if v.strip()), "")
    by, year = first("albumartist"), re.search(r"(?:19|20)\d\d", " ".join(tag(t, "year")))
    full = ", ".join(t.get(q.FULL) or t.get("artist"))
    main = ", ".join(q.main_artist(t.get("artist"), by)) or by
    genres = [g.strip() for v in tag(t, "genre") for g in re.split(r"[,;/]", v) if g.strip()]
    return {"path": p.relative_to(library).as_posix(), "title": (tag(t, "title") or [p.stem])[0], "artist": main or "Unknown Artist", "full": full,
            "by": by, "album": first("album"), "genres": list(dict.fromkeys(genres)), "year": int(year[0]) if year else 0,
            "secs": round(t.length), "disc": number(tag(t, "disc")), "track": number(tag(t, "track")),
            "rate": getattr(t.f.info, "sample_rate", 0) or 0, "bits": getattr(t.f.info, "bits_per_sample", 0) or 0, **fit.facts(t)}


def index(library):
    """Every song, reading only the files that changed since last time."""
    store = q.CACHE / f"songs-{q.sha(str(library).encode())[:10]}.json"
    try:
        old = json.loads(store.read_text(encoding="utf-8"))
        old = old["songs"] if old["v"] == 3 else {}
    except Exception:
        old = {}
    files = [d / f for d, _, fs in q.walk(library) if not any(f.lower().endswith(q.UNFINISHED) for f in fs) for f in fs if Path(f).suffix.lower() in q.KINDS]
    new = {}
    for i, p in enumerate(files, 1):
        if i % 50 == 0:
            q.progress("Reading your songs", i, len(files))
        if q.STOP.is_set():
            break
        try:
            st = os.stat(p)
            if host.in_cloud(st):
                continue
            stamp, rel = [st.st_mtime_ns, st.st_size], p.relative_to(library).as_posix()
            new[rel] = old[rel] if rel in old and old[rel][0] == stamp else [stamp, read_song(p, library)]
        except Exception:
            continue
    if new != old and not q.STOP.is_set():
        q.write_file(store, json.dumps({"v": 3, "songs": new}, ensure_ascii=False).encode())
    return [{**s, "bytes": stamp[1]} for stamp, s in new.values()]


# ---------- how popular each song is, from Deezer ----------
OTHER_VERSION = re.compile(r"\b(live|remix|rmx|instrumental|a ?cappella|demo|karaoke|tribute|cover)\b", re.I)


def loose_title(title):
    """The bare name, for popularity only: "Seas Of Cheese - 2013 Mix" counts as "Seas Of Cheese"."""
    names, numbers, _ = q.title_parts(re.sub(r"\s+[-–]\s+[^-–]*$", "", q.FEAT.sub("", title)) or title)
    return names, numbers


def related_artist(want, got):
    """Also accepts Jimi Hendrix for The Jimi Hendrix Experience, or one half of a duo."""
    if q.same_artist(want, got):
        return True
    a, b = artist_key(want).split(), artist_key(got).split()
    parts = [artist_key(x) for x in re.split(r"\s*[,;/&+]\s*|\s+(?:x|and|with|vs\.?)\s+", want, flags=re.I)]
    return bool(b) and (" ".join(b) in parts or (len(b) > 1 and " ".join(b) in " ".join(a)))


class Popularity:
    def __init__(self):
        self.store, self.lock, self.next = q.CACHE / "popularity.json", threading.Lock(), 0.0
        try:
            self.data = json.loads(self.store.read_text(encoding="utf-8"))
        except Exception:
            self.data = {}

    def ask(self, url):
        """One request, at most 8 a second since Deezer allows 10."""
        for wait in (0, 3, 6):
            if q.STOP.wait(wait):
                raise InterruptedError
            with self.lock:
                now = time.monotonic()
                self.next = max(self.next, now) + 0.125
                pause = self.next - now
            time.sleep(pause)
            data = json.loads(q.fetch("https://api.deezer.com/" + url))
            if data.get("error", {}).get("code") not in (4, 700):  # too many requests, or busy
                return data.get("data", []) if "error" not in data else []
        raise OSError("Deezer is busy")

    def fresh(self, key):
        e = self.data.get(key)
        return e is not None and time.time() - e["t"] < FRESH and (not key.startswith("a|") or "editor" in e)  # older versions didn't look for Deezer's playlist

    def album(self, artist, album):
        album = re.sub(r"\s*[\(\[]?\b(?:cd|disc|disk)\s*\d+[\)\]]?\s*$", "", album, flags=re.I) or album
        found = [r for r in self.ask("search/album?limit=15&q=" + urllib.parse.quote(re.sub(r"[\(\[].*?[\)\]]", "", f"{artist} {album}")))
                 if q.same_artist(artist, r["artist"]["name"]) and q.same_album(album, r["title"])]
        out, ids = {}, set()
        for r in found[:2]:
            ids.add(r["artist"]["id"])
            for x in self.ask(f"album/{r['id']}/tracks?limit=200"):
                k = title_key(x["title"])
                out[k] = max(out.get(k, 0), x["rank"])
        return {"ranks": out, "artist": next(iter(ids), None)}

    def artist(self, name, known):
        if not known:
            known = next((r["id"] for r in self.ask("search/artist?limit=5&q=" + urllib.parse.quote(name)) if artist_key(r["name"]) == artist_key(name)), None)
        out = {}
        for x in self.ask(f"artist/{known}/top?limit=100") if known else []:
            k = title_key(x["title"])
            out[k] = max(out.get(k, 0), x["rank"])
        return {"ranks": out, "editor": self.editor(name)}  # ranks stays in the order of Deezer's own list, biggest first

    def editor(self, name):
        """The songs in Deezer's own "100% ARTIST" playlist, in its order. Most well-known artists have one."""
        same = lambda title: title.startswith("100%") and artist_key(title[4:]) == artist_key(name)
        found = next((r["id"] for r in self.ask("search/playlist?limit=50&q=" + urllib.parse.quote("100% " + name)) if same(r["title"]) and r["user"]["name"] == "Deezer Artist Editor"), None)
        return list(dict.fromkeys(title_key(x["title"]) for x in self.ask(f"playlist/{found}/tracks?limit=100"))) if found else []

    def song(self, artist, title):
        plain = q.FEAT.sub("", title) or title
        want, version = loose_title(title), bool(OTHER_VERSION.search(title))
        found = self.ask("search/track?limit=25&q=" + urllib.parse.quote(" ".join([artist, re.sub(r"[\(\[].*?[\)\]]|\s[-–]\s[^-–]*$", "", plain).strip() or plain])))
        ranks = [x["rank"] for x in found if related_artist(artist, x["artist"]["name"]) and (title_key(x["title"]) == title_key(title) or
                 (not version and not OTHER_VERSION.search(x["title"]) and q.close(loose_title(x["title"])[0], want[0]) and loose_title(x["title"])[1] == want[1]))]
        return {"ranks": {title_key(title): max(ranks)} if ranks else {}}

    def save(self):
        q.write_file(self.store, json.dumps(self.data, ensure_ascii=False).encode())

    def keys(self, s):
        a = artist_key(s["artist"])
        return "a|" + a, f"l|{artist_key(s['by'] or s['artist'])}|{s['album'].casefold()}", f"s|{a}|{title_key(s['title'])}"

    def missing(self, songs):
        def known(s):
            a, l, k = self.keys(s)
            return self.fresh(a) and (self.fresh(l) or self.fresh(k) or title_key(s["title"]) in self.data[a]["ranks"])
        return sum(not known(s) for s in songs)

    def update(self, songs):
        """Look up albums, then artists, then single songs that are still unknown. Returns False if Deezer can't be reached."""
        failures = 0

        def batch(text, jobs):
            nonlocal failures
            with cf.ThreadPoolExecutor(6) as pool:
                running = {pool.submit(fn, *args): k for k, (fn, *args) in jobs.items()}
                for n, j in enumerate(cf.as_completed(running), 1):
                    q.progress(text, n, len(jobs))
                    try:
                        self.data[running[j]] = {"t": time.time(), **j.result()}
                    except InterruptedError:
                        pass
                    except Exception:
                        failures += 1
                    if q.STOP.is_set() or failures > 12:
                        pool.shutdown(wait=True, cancel_futures=True)
                        break
            self.save()
            return not q.STOP.is_set() and failures <= 12

        various = lambda s: artist_key(s["by"]) in ("various artists", "various", "va")
        jobs = {}
        for s in songs:
            k = self.keys(s)[1]
            if s["album"] and not various(s) and not self.fresh(k):
                jobs[k] = (self.album, s["by"] or s["artist"], s["album"])
        if not batch("Looking up your albums", jobs):
            return failures <= 12
        ids, jobs = {}, {}
        for s in songs:
            a, l, _ = self.keys(s)
            if artist_key(s["by"] or s["artist"]) == artist_key(s["artist"]) and self.data.get(l, {}).get("artist"):
                ids[a] = self.data[l]["artist"]
        for s in songs:
            a = self.keys(s)[0]
            if not self.fresh(a) and artist_key(s["artist"]):
                jobs[a] = (self.artist, s["artist"], ids.get(a))
        if not batch("Looking up your artists", jobs):
            return failures <= 12
        jobs = {}
        for s in songs:
            a, l, k = self.keys(s)
            t = title_key(s["title"])
            if not self.fresh(k) and not any(t in self.data.get(x, {}).get("ranks", {}) for x in (a, l)):
                jobs[k] = (self.song, s["artist"], s["title"])
        batch("Looking up the last songs", jobs)
        return failures <= 12

    def depths(self, songs):
        """For each song: 0 for an artist's biggest hit up to 1 for the least played, compared with that artist's other songs,
        and how big a hit it is next to other artists' songs, 1 being the biggest. None for both if Deezer doesn't have it.

        Deezer's list of an artist's top songs comes first, helped by its own playlist of them. Its rank number follows recent plays
        of one copy of a song, and puts In Da Club behind a dozen smaller 50 Cent songs, so it only orders what those two leave out."""
        best = collections.defaultdict(dict)
        for s in songs:
            a, l, k = self.keys(s)
            t = title_key(s["title"])
            r = max((self.data.get(x, {}).get("ranks", {}).get(t, 0) for x in (a, l, k)), default=0)
            if r:
                best[a][t] = max(best[a].get(t, 0), r)
        place, size = {}, {}
        for a, own in best.items():
            e = self.data.get(a, {})
            pool = {**e.get("ranks", {}), **own}
            score = collections.Counter()
            for songs_in_order, weight in ((e.get("ranks", {}), 1), (e.get("editor", []), 0.5)):
                for i, t in enumerate(songs_in_order):
                    score[t] += weight / (10 + i)
            place[a] = {t: i for i, t in enumerate(sorted(pool, key=lambda t: (-score[t], -pool[t], t)))}
            top = sorted(pool.values(), reverse=True)[:5]
            size[a] = min(1, sum(top) / len(top) / 1_000_000)
        out = {}
        for s in songs:
            a = self.keys(s)[0]
            t = title_key(s["title"])
            r, pool = best[a].get(t), place.get(a, {})
            if not r:
                out[s["path"]] = None, None
                continue
            depth = 1 - min(r, 1_000_000) / 1_000_000 if len(pool) < 5 else pool[t] / (len(pool) - 1)  # with too few to compare, use the rank itself
            out[s["path"]] = round(depth, 3), round((1 - depth) * size[a], 4)
        return out


# ---------- choosing between copies of a song ----------
def preference(s):
    """Lower is better: the original album before a compilation, then the oldest."""
    various = artist_key(s["by"]) in ("various artists", "various", "va")
    return (bool(COLLECTION.search(s["album"])) or various, s["year"] or 9999, s["path"])


# ---------- reading other people's lists ----------
def split_line(line):
    """Possible (artist, title) pairs for a line of text."""
    line = re.sub(r"^\s*(?:#?\d{1,3}\s*[.):\-]\s+|[-•*–]\s+)", "", line).strip()
    line = re.sub(r"\s*[\(\[]?\b\d{1,2}:\d\d\b[\)\]]?\s*$", "", line).strip()
    out = []
    for m in re.finditer(r"\s+[-–—|]\s+|\t+", line):
        a, b = line[:m.start()].strip(), line[m.end():].strip()
        out += [(a, b), (b, a)]
    if m := re.match(r"(.+)\s+by\s+(.+)$", line, re.I):
        out.append((m[2], m[1]))
    return line, [(a.strip('"“” '), b.strip('"“” ')) for a, b in out if a and b]


def parse(text):
    """[(what it says, [(artist, title), ...], album)] from an M3U or plain lines."""
    text = text.lstrip("\ufeff").strip()
    out, ext = [], None
    m3u = text.startswith("#EXTM3U")
    for line in text.splitlines():
        line = line.strip()
        if line.startswith("#EXTINF:"):
            ext = line.split(",", 1)[-1].strip()
        elif line and not (line.startswith("#") and (m3u or line.startswith("#EXT"))):
            if m3u:
                line = ext or re.sub(r"^\d+[\s.\-]+", "", Path(line.replace("\\", "/")).stem)
            says, pairs = split_line(line)
            out.append((says, pairs, ""))
            ext = None
    return out


def deezer_playlist(number):
    p = json.loads(q.fetch(f"https://api.deezer.com/playlist/{number}"))
    if "error" in p:
        raise q.Halt("Deezer can't find that playlist. It may be private.")
    out, url = [], f"https://api.deezer.com/playlist/{number}/tracks?limit=300"
    while url and len(out) < 3000:
        d = json.loads(q.fetch(url))
        out += [(f"{x['artist']['name']} - {x['title']}", [(x["artist"]["name"], x["title"])], x.get("album", {}).get("title", "")) for x in d.get("data", [])]
        url = d.get("next")
    return p.get("title", ""), out


def match(entries, songs):
    """Find each entry in the library. Only the same song by the same artist counts."""
    by_title = collections.defaultdict(list)
    for s in songs:
        by_title[title_key(s["title"])].append(s)
    found, missing = [], []
    for says, pairs, album in entries:
        hits = []
        for artist, title in pairs:
            hits = [s for s in by_title.get(title_key(title), []) if any(q.same_artist(artist, n) or q.same_artist(n, artist) for n in {s["artist"], s["full"], s["by"], *q.main_artist([s["full"]])} if n)]
            if hits:
                break
        if hits:
            same = [s for s in hits if album and s["album"] and q.same_album(album, s["album"])]
            best = min(same or hits, key=preference)["path"]
            if best not in found:
                found.append(best)
        else:
            missing.append(says)
    return found, missing


# ---------- playlist files ----------
def entry_path(rel, style, folder):
    if style == "relative":
        return "../" * len(Path(folder).parts) + rel
    if style == "/":
        return style + rel
    return style + rel.replace("/", "\\")  # full path from the top of the card


def resolve(line, folder, library, known):
    """The library song a playlist line points to, or None."""
    line = line.replace("\\", "/")
    if (rest := host.inside(line, library)) is not None:
        tail = rest
    elif re.match(r"[A-Za-z]:/", line):
        tail = line[3:]
    elif line.startswith("/"):
        tail = line.lstrip("/")
    else:
        full = os.path.normpath(folder / line)
        try:
            tail = os.path.relpath(full, library).replace(os.sep, "/")
        except ValueError:  # on another Windows drive
            return None
    return known.get(q.unicodedata.normalize("NFC", tail).casefold())


def saved(library, songs):
    known = {q.unicodedata.normalize("NFC", s["path"]).casefold(): s["path"] for s in songs}
    out = []
    places = [library, *(library / p["folder"] for p in formats())]
    for d in dict.fromkeys(places):
        for p in sorted(d.glob("*.m3u*")) if d.is_dir() else []:
            if p.name[0] == "." or p.suffix.lower() not in (".m3u", ".m3u8"):
                continue
            try:
                data = p.read_bytes()
            except OSError:
                continue
            try:
                text = data.decode("utf-8-sig")
            except UnicodeDecodeError:
                text = data.decode("cp1252", "replace")
            paths, missing = [], []
            for line in text.splitlines():
                if line.strip() and line[0] != "#":
                    hit = resolve(line.strip(), d, library, known)
                    paths.append(hit) if hit else missing.append(Path(line.replace("\\", "/")).name)
            out.append({"name": p.stem, "file": p.relative_to(library).as_posix(), "paths": paths, "missing": missing})
    return out


def players():
    return json.loads((Path(__file__).resolve().parent / "players.json").read_text(encoding="utf-8"))


def formats():
    return [f for p in players() for f in p["playlists"] if f.get("folder")]


def album_key(s):
    return (s["by"] or s["artist"]) + "\x01" + s["album"]


def m3u(rows, f):
    """A playlist file for (song, its path from the top of the card) pairs."""
    lines = ["#EXTM3U"]
    for s, path in rows:
        lines += [f"#EXTINF:{s['secs']}, {s['artist']} - {s['title']}".replace("\n", " "), entry_path(q.unicodedata.normalize("NFC", path), f["style"], f["folder"])]  # accents the way cards store them
    end = "\r\n" if f.get("crlf") else "\n"
    return (end.join(lines) + end).encode("utf-8")


def save(library, request):
    f = next((f for f in formats() if f["id"] == request["format"]), None)
    if not f:
        raise q.Halt("This player's firmware can't read playlists.")
    name = BAD_NAME.sub("-", request["name"]).strip().strip(".").strip()[:100]
    name = host.file_name(name) if name else name
    if not name or not request["paths"]:
        raise q.Halt("Give the playlist a name and at least one song.")
    songs = {s["path"]: s for s in index(library)}
    gone = [p for p in request["paths"] if p not in songs]
    if gone:
        raise q.Halt(f"{Path(gone[0]).name} isn't in your library any more" + (f", and neither are {len(gone) - 1} others" if len(gone) > 1 else "") + ". Remove it or make the playlist again.")
    folder = library / f["folder"]
    dest = folder / f"{name}.{f.get('ext', 'm3u')}"
    old = request.get("old")  # the file this playlist was opened from or saved in
    was = library / old if old and any(x["file"] == old for x in saved(library, [])) else None
    itself = bool(was and dest.exists() and os.path.samefile(was, dest))
    if dest.exists() and not itself and not request.get("replace"):
        return q.emit(type="exists", name=name)
    if itself and was.name != dest.name:  # only capital letters changed
        os.rename(was, dest)
    data = m3u([(songs[p], p) for p in request["paths"]], f)
    q.write_file(dest, data)
    back = next(x for x in saved(library, list(songs.values())) if x["file"] == dest.relative_to(library).as_posix())  # read it again to be sure
    if back["paths"] != request["paths"] or (f["style"] == "relative" and not all((folder / entry_path(p, "relative", f["folder"])).is_file() for p in request["paths"])):
        raise q.Halt("The playlist was saved but doesn't read back correctly.")
    if request.get("rename") and was and not itself and was.parent == folder:  # it has a new name, so the file with the old one goes
        was.unlink(missing_ok=True)
    q.emit(type="saved", file=back["file"], name=name)


def send_songs(library, songs, pop, reached=True):
    depth = pop.depths(songs)
    prefer = {s["path"]: i for i, s in enumerate(sorted(songs, key=preference))}
    rows = [{"by": s["by"] or s["artist"], **{k: s[k] for k in ("path", "title", "artist", "album", "genres", "year", "secs", "disc", "track", "bytes")},
             "key": artist_key(s["artist"]) + "|" + title_key(s["title"]), "depth": depth[s["path"]][0], "hit": depth[s["path"]][1], "prefer": prefer[s["path"]]} for s in songs]
    q.emit(type="songs", songs=rows, genres=genres.groups(songs), saved=saved(library, songs), unknown=pop.missing(songs), reached=reached)


# ---------- the tags of one album, to look through ----------
SHOWN = {"title", "artist", "album", "albumartist", "album artist", "tracknumber", "discnumber", "genre", "date", "year", "originaldate", "originalyear",
         "tit2", "tpe1", "tpe2", "talb", "trck", "tpos", "tcon", "tdrc", "tdor", "\xa9nam", "\xa9art", "aart", "\xa9alb", "\xa9gen", "\xa9day", "trkn", "disk",
         "track", "disc", "author", "wm/albumartist", "wm/albumtitle", "wm/genre", "wm/year", "wm/tracknumber", "wm/partofset",
         "metadata_block_picture", "covr", "wm/picture", q.FULL, *q.RG}


def more_tags(t):
    """Everything else written in the file, as (name, text)."""
    out = []
    for name in dict.fromkeys(k.split(":")[0] if t.family == "id3" else k for k in t.f.tags.keys()):
        frames = t.f.tags.getall(name) if t.family == "id3" else [t.f.tags[name]]
        for v in frames:
            label = name
            if t.family == "id3":
                label = getattr(v, "desc", "") or {"COMM": "Comment", "USLT": "Lyrics"}.get(name, name)
                v = getattr(v, "text", None)
            values = v if isinstance(v, (list, tuple)) else [v]
            text = "; ".join(bytes(x).decode("utf-8", "replace") if isinstance(x, bytes) else str(x) for x in values if x is not None)
            label = label.split(":")[-1]
            if text.strip() and "\0" not in text and label.lower() not in SHOWN and not label.lower().startswith("cover art"):
                out.append([label, text.strip()[:400]])
    return out


def album_tags(paths):
    """What each song's tags say right now, with anything that looks wrong for the album."""
    rows = []
    for p in paths:
        try:
            t = q.Track(p)
        except Exception:
            rows.append({"path": str(p), "file": p.name, "title": "", "secs": 0, "tags": [], "more": [], "notes": ["This song can't be read"], "_": None})
            continue
        join = lambda v: ", ".join(x.strip() for x in v if x.strip())
        front = next((d for k, d in t.pics() if k == 3), None) or next((d for _, d in t.pics()), None)
        try:
            size = "%d × %d" % q.Image.open(q.io.BytesIO(front)).size if front else ""
        except Exception:
            size = "Can't be read"
        v = {"Title": join(tag(t, "title")), "Artist": join(t.get("artist")), "Full artist": join(t.get(q.FULL)), "Album": join(t.get("album")),
             "Album artist": join(t.get("albumartist")), "Track": join(tag(t, "track")), "Disc": join(tag(t, "disc")), "Year": join(tag(t, "year"))[:10],
             "Genre": join(tag(t, "genre")), "Song volume": join(t.get(q.RG[0])), "Album volume": join(t.get(q.RG[2])), "Cover": size}
        rows.append({"path": str(p), "file": p.name, "title": v["Title"], "secs": round(t.length), "tags": [[k, x] for k, x in v.items() if x or k not in ("Full artist", "Disc")],
                     "more": more_tags(t), "notes": [f"No {k.lower()}" for k in ("Title", "Artist", "Album", "Track") if not v[k]], "_": (v, number(tag(t, "disc")), number(tag(t, "track")))})
    good = [r for r in rows if r["_"]]
    used = {}
    for r in good:
        v, disc, track = r["_"]
        place = (str(Path(r["path"]).parent), disc, track)
        if track and place in used:
            r["notes"].append(f"Track {track} is used twice")
            if (n := f"Track {track} is used twice") not in used[place]["notes"]:
                used[place]["notes"].append(n)
        used.setdefault(place, r)
    for k in ("Album", "Album artist"):
        seen = {}
        for r in good:
            seen.setdefault(r["_"][0][k], []).append(r)
        if len(seen) > 1:
            usual = max(seen, key=lambda x: len(seen[x]))
            for value, rs in seen.items():
                if value != usual and (value or k != "Album"):
                    for r in rs:
                        r["notes"].append(f"{k} differs from the other songs" if value else f"No {k.lower()}, but other songs have one")
    rows.sort(key=lambda r: (str(Path(r["path"]).parent), *(r["_"][1:] if r["_"] else (999, 999)), r["file"]))
    for r in rows:
        r["disc"], r["track"] = r.pop("_")[1:] if r["_"] else (r.pop("_") and 0, 0)
        r["disc"] = r["disc"] or 0
    return rows


def main():
    a = argparse.ArgumentParser()
    a.add_argument("folder")
    a.add_argument("do", choices=["songs", "popularity", "import", "save", "tags"])
    a.add_argument("--list")
    opt = a.parse_args()
    q.JSON = True

    def listen():
        sys.stdin.readline()
        q.STOP.set()

    threading.Thread(target=listen, daemon=True).start()
    try:
        library = q.check_library(opt.folder)
        if opt.do == "save":
            save(library, json.loads(Path(opt.list).read_text(encoding="utf-8")))
        elif opt.do == "tags":
            q.emit(type="tags", songs=album_tags([Path(p) for p in json.loads(Path(opt.list).read_text(encoding="utf-8"))]))
        elif opt.do == "import":
            data = Path(opt.list).read_bytes()
            try:
                text = data.decode("utf-8-sig")
            except UnicodeDecodeError:
                text = data.decode("cp1252", "replace")
            name, link = "", text.strip()
            if re.fullmatch(r"\S+", link) and "spotify" in link:
                raise q.Halt("Spotify links can't be read here. Paste the song list as text, one song per line.")
            if m := re.fullmatch(r"\S*deezer\.com/\S*playlist/(\d+)\S*", link):
                name, entries = deezer_playlist(m[1])
            elif re.fullmatch(r"https?://\S+", link):
                raise q.Halt("Only links to public Deezer playlists work. For others, paste the song list as text.")
            elif re.search(r"[,;]", head := link.split("\n", 1)[0]) and re.search(r"\b(track|title|song|name)\b", head, re.I) and re.search(r"\bartist", head, re.I) and " - " not in head:
                raise q.Halt("CSV files can't be imported. Paste the songs as text, one per line, like Artist - Title.")
            else:
                entries = parse(text)
            if not entries:
                raise q.Halt("There are no songs in that list.")
            found, missing = match(entries, index(library))
            q.emit(type="matched", name=name, paths=found, missing=missing)
        else:
            songs, pop, reached = index(library), Popularity(), True
            if opt.do == "popularity":
                reached = pop.update(songs)
            send_songs(library, songs, pop, reached)
    except q.Halt as x:
        q.emit(type="error", text=str(x))
    except Exception as x:
        import traceback
        text = "Can't reach the internet right now." if isinstance(x, urllib.error.URLError) else f"Something unexpected happened: {x}"
        q.emit(type="error", text=q.FULL_DISK if q.disk_full(x) else text, detail=traceback.format_exc())
    sys.stdout.flush()
    os._exit(0)


if __name__ == "__main__":
    import urllib.error
    main()
