"""Fits songs to one player while they're copied to it: its own cover size, artist names and simple tags. The library is only read.

A player's needs ("fit") are {"covers": bool, "size": px, "feat": "off" | "on" | "leave", "tidy": bool}.
Covers in each size are kept on the computer, in STATE/covers/SIZE, so every album's cover is made once and players of one size share it.
"""
import io, json, os, shutil, tempfile, time
from pathlib import Path

import daptimizer as q

COVERS = q.STATE / "covers"
MADE = 1  # goes up when fitted songs should be made again
ORIGINALS = {}  # {(folder, picture): the full-size picture it was made from, or None}


def facts(t):
    """What has to be known about a song to fit it, kept in the song index."""
    pics = []
    for typ, d in t.pics():
        side, plain = q.inspect(d) or (0, False)
        pics.append([typ, q.sha(d), side, plain])
    return {"names": t.get("artist"), "guests": t.get(q.FULL), "untidy": t.untidy(), "pics": pics}


def too_big(pic, fit):
    """Whether a player needs its own copy of this picture. One that can't be read is left alone."""
    _, _, side, plain = pic
    return bool(fit.get("covers") and side and (side > fit["size"] or not plain))


def names(s, fit):
    """The artist this player should show, or None when the library's is right."""
    if fit.get("feat") == "off":
        new = q.main_artist(s["names"], s["by"])
    elif fit.get("feat") == "on" and q.main_artist(s["guests"], s["by"]) == s["names"]:
        new = s["guests"]
    else:
        return None
    return new if new and new != s["names"] else None


def recipe(s, fit):
    """What is done to a song for this player, as a short text that changes when the result would. "" copies the song as it is."""
    if not fit:
        return ""
    pics, who, tidy = [p[1] for p in s["pics"] if too_big(p, fit)], names(s, fit), bool(fit.get("tidy") and s["untidy"])
    if not (pics or who or tidy):
        return ""
    return q.sha(json.dumps([MADE, pics, fit["size"] if pics else 0, who, tidy]).encode())[:16]


def suits(on_card, s, fit):
    """Whether a song on the card, which this app has no note of, is what fitting this one would give."""
    return recipe(on_card, fit) == "" and on_card["names"] == (names(s, fit) or s["names"]) and len(on_card["pics"]) == len(s["pics"])


# ---------- covers in each size ----------
def original(folder, h, side, data):
    """The full-size picture saved in the album's Artwork folder, where this one was made from it."""
    key = str(folder), h
    if key not in ORIGINALS:
        best = None
        for p in sorted((folder / "Artwork").glob("Original *")):
            try:
                d = p.read_bytes()
                big = (q.inspect(d) or (0,))[0]
                if big > max(side, best[0] if best else 0) and q.same_picture(d, data):
                    best = big, p
            except OSError:
                pass
        ORIGINALS[key] = best and best[1]
    return ORIGINALS[key]


def cover(folder, h, side, size, get):
    """A picture in a player's size, from the ones made before where it can be. `get` reads the picture itself."""
    p = COVERS / str(size) / f"{h}.jpg"
    try:
        data = p.read_bytes()
        now = q.inspect(data)
        if now and now[1] and now[0] <= size:
            os.utime(p)  # still in use
            return data
    except OSError:
        pass
    data = get()
    big = original(folder, h, side, data)
    small = q.shrink(big.read_bytes() if big else data, size)
    q.write_file(p, small)
    return small


def make_covers(library, songs, sizes, folder_images):
    """Makes the covers these sizes need ahead of time. Returns how many there are now for each size."""
    todo = {}
    for s in songs:
        for i, (_, h, side, plain) in enumerate(s["pics"]):
            for n in sizes:
                if side and (side > n or not plain):
                    todo.setdefault((h, n), (library / s["path"], i, side))
    for path, (h, side, plain) in folder_images.items():
        for n in sizes:
            if side and (side > n or not plain):
                todo.setdefault((h, n), (library / path, None, side))
    count, failed = {n: 0 for n in sizes}, 0
    for k, ((h, n), (path, i, side)) in enumerate(todo.items(), 1):
        if q.STOP.is_set():
            break
        if k % 5 == 0:
            q.progress(f"Making covers, {k} of {len(todo)}", k, len(todo))
        try:
            cover(path.parent, h, side, n, lambda: path.read_bytes() if i is None else q.Track(path).pics()[i][1])
            count[n] += 1
        except q.Halt:
            raise
        except Exception:
            failed += 1  # made while syncing instead, which says what is wrong with the song
    drop_old()
    return count, failed


def drop_old(days=180):
    """Covers no player has needed for a long time, such as those of albums that are gone. They're made again when needed."""
    for p in COVERS.glob("*/*.jpg"):
        try:
            if time.time() - p.stat().st_mtime > days * 86400:
                p.unlink()
        except OSError:
            pass


# ---------- songs ----------
def fitted(src, s, fit):
    """A copy of the song for this player, in a temporary file the caller deletes. The music in it is proven to be the same."""
    fd, tmp = tempfile.mkstemp(prefix="daptimizer-", suffix=src.suffix)
    os.close(fd)
    tmp = Path(tmp)
    try:
        shutil.copyfile(src, tmp)
        t = q.Track(tmp)
        now = facts(t)
        if who := names(now | {"by": s["by"]}, fit):
            t.set("artist", who)
            t.set(q.FULL, now["names"] if fit["feat"] == "off" else [])
        if any(too_big(p, fit) for p in now["pics"]):
            pics = t.pics()
            t.set_pics([(typ, cover(src.parent, h, side, fit["size"], lambda: data) if too_big([typ, h, side, plain], fit) else data)
                        for (typ, data), (_, h, side, plain) in zip(pics, now["pics"])])
        if fit.get("tidy") and t.untidy():
            t.tidy()
        t.save()
        if q.audio_md5(tmp) != q.audio_md5(src):
            raise RuntimeError("the audio check failed, so it wasn't copied")
        return tmp
    except BaseException:
        tmp.unlink(missing_ok=True)
        raise
