#!/usr/bin/env python3
"""Finds music in different places on the computer and copies it into one folder, as Artist/Album/01 Title.

The app runs it as: organize.py FOLDER places | look | gather | undo  --list REQUEST.json   (one JSON object per line on stdout)
The music it finds is only ever read: it's copied, never moved or changed. Nothing in FOLDER is replaced.
"undo" removes the copies the last run made, but only those that haven't changed and whose original is still there.
"""
import argparse, collections, datetime, json, os, shutil, sys, threading, uuid
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import daptimizer as q
import playlists as pl
import sync as sy
from daptimizer import host

RUNS = q.STATE / "gathered"
NOT_MUSIC = {"library", "appdata", "application data", "node_modules", "site-packages", "applications", "program files", "program files (x86)", "windows",
             "programdata", "snap", "steamapps", "$recycle.bin", "system volume information"}  # apps keep their own sounds here
fold = sy.fold


def usual_places():
    """Where music tends to be, as (name, folder, looked through unless the person says no)."""
    home = Path.home()
    out = [("Music", home / "Music", True), ("Downloads", home / "Downloads", True), ("Desktop", home / "Desktop", True), ("Documents", home / "Documents", False)]
    out += [("Your whole home folder", home, False)]
    for top in host.mounts():
        try:
            if os.path.samefile(top, Path.home().anchor) or sy.read_card(top, home):
                continue  # the computer's own drive, and players, whose music comes in from the Sync page
        except OSError:
            continue
        out.append(((host.drive(top) or {}).get("name") or top.name or str(top), top, False))
    return [(n, p, on) for n, p, on in out if p.is_dir()]


def runs(target):
    out = []
    for p in sorted(RUNS.glob("*.jsonl")) if RUNS.is_dir() else []:
        rows = []
        for line in p.read_text(encoding="utf-8", errors="replace").splitlines():
            try:
                rows.append(json.loads(line))
            except ValueError:
                pass  # cut short by a crash
        if len(rows) > 1 and rows[0].get("folder") == str(target):
            out.append((p, rows[1:]))
    return out


def places(target):
    last = runs(target)
    q.emit(type="places", places=[{"name": n, "path": str(p), "on": on} for n, p, on in usual_places()],
           undo={"date": last[-1][0].stem[:19], "files": len({r["path"] for r in last[-1][1]})} if last else None)


def songs_in(tops, target, skipped):
    """(folder, song files) for every folder in these places, each once. Leaves out the folder everything goes to."""
    seen = {str(target)}
    for top in tops:
        for d, ds, fs in q.walk(top):
            if q.STOP.is_set():
                return
            if str(d) in seen:
                ds[:] = []
                continue
            seen.add(str(d))
            ds[:] = [x for x in ds if fold(x) not in NOT_MUSIC and str(d / x) not in seen]
            music = [f for f in fs if Path(f).suffix.lower() in q.KINDS]
            if music and any(f.lower().endswith(q.UNFINISHED) for f in fs):
                skipped["unfinished"] += len(music)
                music = []
            yield d, music


def who(songs):
    """The artist an album in one folder goes under, for songs with no album artist: the one with most songs, or Various Artists."""
    names = collections.Counter(s["artist"] for s in songs)
    name, n = names.most_common(1)[0]
    return name if n * 2 >= len(songs) else "Various Artists"


def quality(s):
    """How good a copy is, from its size for its length. WAV and AIFF take about twice the room of FLAC for the same sound."""
    return s["bytes"] / max(s["secs"], 1) * (.5 if s["file"].lower().endswith((".wav", ".aif", ".aiff")) else 1)


def look(target, req):
    """Lists the music in the chosen places that isn't in the folder yet, by album."""
    tops, skipped, found = [], collections.Counter(), []
    for p in req["places"]:
        p = host.full(p)
        if not p.is_dir():
            raise q.Halt(f"Can't find {p}. If it's on another drive, connect the drive.")
        if (top := sy.mount_of(p)) and host.may_be_player(top) and sy.read_card(top, Path.home()):
            raise q.Halt(f"{p.name} is on a player or a memory card. Use Bring in music on the Sync page for that.")
        tops.append(p)
    q.progress("Reading your songs")
    songs = pl.index(target) if target.is_dir() else []
    n = 0
    for d, music in songs_in(tops, target, skipped):
        q.progress(f"Looking in {d.name or d}, {n:,} song{'s' * (n != 1)} so far")
        here = []
        for f in music:
            if q.STOP.is_set():
                break
            try:
                st = os.stat(d / f)
                if host.in_cloud(st):
                    skipped["cloud"] += 1
                    continue
                t = {**pl.read_song(d / f, d), "file": str(d / f), "bytes": st.st_size, "tagged": True}
            except Exception:
                skipped["unreadable"] += 1
                continue
            if t["artist"] == "Unknown Artist" and not t["by"]:
                if t["secs"] < 30:
                    skipped["short"] += 1  # a sound effect, not a song
                    continue
                t.update(tagged=False, album=t["album"] or d.name)
            here.append(t)
        for a in {fold(t["album"]) for t in here if t["album"]}:
            loose = [t for t in here if fold(t["album"]) == a and not t["by"] and t["tagged"]]
            for t in loose:
                t["by"] = by if (by := who(loose)) else t["artist"]
        found += here
        n += len(here)
    if q.STOP.is_set():
        raise q.Halt("Stopped.")
    mine, again, albums, have, twice = holds(songs), sy.repeats(), {}, 0, 0
    for t in sorted(found, key=quality, reverse=True):  # the best copy of each song comes first
        if mine(t):
            have += 1
        elif t["tagged"] and again(t):
            twice += 1
        else:
            a = albums.setdefault((fold(pl.album_key(t)), t["tagged"]), {"by": t["by"] or t["artist"], "album": t["album"], "tagged": t["tagged"], "songs": [], "bytes": 0, "from": set()})
            a["songs"].append([t["file"], t["title"], t["disc"], t["track"]])
            a["bytes"] += t["bytes"]
            a["from"].add(os.path.dirname(t["file"]))
    for a in albums.values():
        a["songs"].sort(key=lambda s: (s[2], s[3], s[0]))
        a["from"] = sorted(a["from"])
    near = target
    while not near.is_dir():
        near = near.parent
    q.emit(type="looked", albums=sorted(albums.values(), key=lambda a: (not a["tagged"], fold(a["by"]), fold(a["album"]))), have=have, twice=twice,
           skipped=dict(skipped), free=shutil.disk_usage(near).free, new=sum(len(a["songs"]) for a in albums.values()))


def holds(songs):
    """A test for whether the folder has a song already, on the same album. Songs without tags go by their name and length."""
    have = collections.defaultdict(list)
    bare = lambda t: t["artist"] == "Unknown Artist" and not t["by"]
    key = lambda t: (fold(sy.safe(t["title"])),) if bare(t) else (pl.title_key(t["title"]), pl.artist_key(t["artist"]), fold(t["album"]))
    for s in songs:
        have[key(s)].append(s)
    return lambda t: any(abs(x["secs"] - t["secs"]) <= (1 if bare(t) else 3) and all(not x[n] or not t[n] or x[n] == t[n] for n in ("disc", "track")) for x in have.get(key(t), []))


def copy(src, dest):
    """An instant copy where the drive can make one, else a copy that is read back and compared."""
    when = os.stat(src).st_mtime
    dest.parent.mkdir(parents=True, exist_ok=True)
    tmp = dest.with_name(f".daptmp-{uuid.uuid4().hex[:8]}")
    try:
        if host.clone(src, tmp):
            os.chflags(tmp, 0)  # a locked original must not make a locked copy
            os.chmod(tmp, 0o644)
            os.utime(tmp, (when, when))
            return host.replace(tmp, dest)
    except OSError:
        pass
    finally:
        host.discard(tmp)
    sy.put(dest, sy.read_chunks(src), when, True)


def gather(target, req):
    q.only_one()
    songs, homes, discs = pl.index(target), collections.defaultdict(set), collections.defaultdict(set)
    top, mine = sy.mount_of(target), holds(songs)
    for s in songs:
        homes[fold(pl.album_key(s))].add(os.path.dirname(s["path"]))
    todo, problems, folders = [], [], collections.defaultdict(lambda: [set(), set()])
    for file, by, album in req["songs"]:
        src = Path(file)
        try:
            if src.suffix.lower() not in q.KINDS or not src.is_file() or src.is_relative_to(target):
                raise RuntimeError("it isn't there any more")
            t = pl.read_song(src, src.parent)
            if t["artist"] != "Unknown Artist" or t["by"]:
                t["by"] = by
            t["album"] = album
            if not mine(t):
                todo.append((src, t, src.stat().st_size))
                discs[fold(pl.album_key(t))].add(t["disc"])
        except Exception as x:
            problems.append(f"{src.name}: {getattr(x, 'strerror', None) or x}")
    total = sum(n for *_, n in todo)
    device = os.stat(target).st_dev
    extra = sum(n for s, _, n in todo if sys.platform != "darwin" or os.stat(s).st_dev != device)  # on one Mac drive, copies share their room
    if extra + (1 << 30) > shutil.disk_usage(target).free:
        raise q.Halt("There isn't enough room for this music on that drive. Choose fewer albums or a folder on another drive.")
    RUNS.mkdir(parents=True, exist_ok=True)
    record = RUNS / f"{datetime.datetime.now():%Y-%m-%d %H.%M.%S}-{uuid.uuid4().hex[:4]}.jsonl"
    done, sent, stopped = 0, 0, False
    with open(record, "a", encoding="utf-8") as log:
        def note(row):
            log.write(json.dumps(row, ensure_ascii=False) + "\n")
            log.flush()

        def bring(src, dest):
            note({"path": str(dest), "from": str(src)})  # written first, so that a crash can't leave a copy nobody knows of
            copy(src, dest)
            st = dest.stat()
            note({"path": str(dest), "from": str(src), "size": st.st_size, "time": st.st_mtime})

        note({"folder": str(target)})
        try:
            for i, (src, t, n) in enumerate(todo, 1):
                if q.STOP.is_set():
                    raise sy.Stopped
                q.progress(f"Copying {i:,} of {len(todo):,}: {t['title']}", sent, total or 1)
                album = fold(pl.album_key(t))
                home = homes.get(album, set()) - {""}
                folder = next(iter(home)) if len(home) == 1 else f"{sy.safe(t['by'] or t['artist'])}/{sy.safe(t['album'] or 'Unknown Album')}"
                number = f"{t['track']:02d} " if t["track"] else ""
                if number and max(discs[album]) > 1:
                    number = f"{t['disc'] or 1}-{number}"
                stem, k = f"{folder}/{number}{sy.safe(t['title'])}", 1
                dest = target / (stem + src.suffix.lower())
                while os.path.lexists(dest):
                    k += 1
                    dest = target / f"{stem} ({k}){src.suffix.lower()}"
                try:
                    bring(src, dest)
                    done += 1
                    words = src.with_suffix(".lrc")
                    if words.is_file() and not os.path.lexists(dest.with_suffix(".lrc")):
                        bring(words, dest.with_suffix(".lrc"))
                    folders[src.parent][0].add(dest.parent)
                    folders[src.parent][1].add(album)
                except (OSError, RuntimeError) as x:
                    if sy.library_gone(target, top, x):
                        raise q.Halt("The drive you're copying to was disconnected, so it stopped. Songs already copied are fine.") from x
                    if q.disk_full(x):
                        raise q.Halt("The drive you're copying to is full, so it stopped. Songs already copied are fine.") from x
                    problems.append(f"{src.name}: {getattr(x, 'strerror', None) or x}")
                sent += n
            for src, (dests, albums) in folders.items():  # the folder image, where the folder holds one album
                if len(dests) == len(albums) == 1:
                    names = sorted((n for n in os.listdir(src) if n[0] != "." and Path(n).stem.lower() in q.COVER_NAMES and Path(n).suffix.lower() in q.COVER_EXTS),
                                   key=lambda n: q.COVER_NAMES.index(Path(n).stem.lower()))
                    d = next(iter(dests))
                    if names and not any(Path(n).stem.lower() in q.COVER_NAMES for n in os.listdir(d)):
                        try:
                            bring(src / names[0], d / ("cover" + Path(names[0]).suffix.lower()))
                        except (OSError, RuntimeError) as x:
                            problems.append(f"{names[0]}: {getattr(x, 'strerror', None) or x}")
        except sy.Stopped:
            stopped = True
        except q.Halt as x:
            stopped = True
            problems.insert(0, str(x))
    if not done:
        record.unlink(missing_ok=True)
    q.emit(type="gathered", new=done, problems=problems, stopped=stopped)


def undo(target):
    """Takes away the copies of the last run. The originals were never touched, so nothing is lost."""
    q.only_one()
    last = runs(target)
    if not last:
        raise q.Halt("There's nothing to undo.")
    record, rows = last[-1]
    rows, gone, kept = {r["path"]: r for r in rows}, 0, 0
    for i, r in enumerate(rows.values(), 1):
        q.progress("Removing the copies", i, len(rows))
        p, src = Path(r["path"]), Path(r["from"])
        try:
            if not os.path.lexists(p):
                continue
            st = p.stat()
            if "size" not in r or not p.is_relative_to(target) or st.st_size != r["size"] or abs(st.st_mtime - r["time"]) > 2.1 or not src.is_file() or src.stat().st_size != r["size"]:
                kept += 1  # changed since, or the only copy left
                continue
            p.unlink()
            sy.drop_stub(p)
            gone += 1
            for d in p.parents:
                if d == target:
                    break
                left = set(os.listdir(d))
                if left - host.LITTER:
                    break
                for n in left:
                    (d / n).unlink()
                d.rmdir()
        except OSError:
            kept += 1
    record.unlink(missing_ok=True)
    q.emit(type="ungathered", gone=gone, kept=kept)


def main():
    a = argparse.ArgumentParser()
    a.add_argument("folder")
    a.add_argument("do", choices=["places", "look", "gather", "undo"])
    a.add_argument("--list")
    opt = a.parse_args()
    q.JSON = True

    def listen():
        sys.stdin.readline()
        q.STOP.set()

    threading.Thread(target=listen, daemon=True).start()
    try:
        target = Path(opt.folder).expanduser()
        if opt.do == "gather" and not target.is_dir():
            if not target.parent.is_dir():
                raise q.Halt(f"Can't find {target.parent}. If it's on another drive, connect the drive.")
            target.mkdir()
        target = host.full(target) if opt.do in ("places", "look") and not target.is_dir() else q.check_library(target)
        req = json.loads(Path(opt.list).read_text(encoding="utf-8")) if opt.list else {}
        {"places": lambda: places(target), "look": lambda: look(target, req), "gather": lambda: gather(target, req), "undo": lambda: undo(target)}[opt.do]()
    except q.Halt as x:
        q.emit(type="error", text=str(x), detail=q.fault(x))
    except Exception as x:
        q.emit(type="error", text=q.FULL_DISK if q.disk_full(x) else f"Something unexpected happened: {x}", detail=q.fault(x))
    sys.stdout.flush()
    os._exit(0)


if __name__ == "__main__":
    main()
