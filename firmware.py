#!/usr/bin/env python3
"""Gets a firmware ready for a player and puts it where the player looks for it. The player then installs it itself, from its own menu.

The app runs it as: firmware.py FOLDER get | check | drives | put  --list REQUEST.json   (one JSON object per line on stdout)
"get" downloads a firmware from its maker, and "check" takes a file the person downloaded. Both make sure it's whole and for this player.
"drives" lists where it can go. "put" copies it there, after the person agreed, and reads it back.
What there is for each player is in players.json, under "firmware". A firmware can be installed in different "ways", depending on what the player runs now.
"put" is the only part that writes to a player or card, and only firmware files at the top of it. It removes other firmware files there when agreed.
For a Q2 it also puts the unpacked update there (UNPACKED), which the player's recovery system installs when it's turned on with Previous held.
On a Q2 that runs Q2 Pod it also adds a small helper (HELPER), so the player installs the firmware by itself once it has its card back.
"""
import argparse, hashlib, io, json, os, re, shutil, subprocess, sys, tarfile, threading, time, urllib.error, urllib.request, zipfile
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import daptimizer as q
import playlists as pl
import sync
from daptimizer import host

KEEP = q.CACHE / "firmware"
BIGGEST = 400_000_000
FILES = {"shanling": r"update\.(tar|bin)", "rockchip": r"[\w .-]+\.img"}  # how firmware files are called on these players
SPARE = 100_000_000  # what the players want free to unpack an update

# Q2 Pod starts a card app with wifi=1 by itself once the card is back from the computer (addon_wifi_reread in its source, since 2.0.0).
# This one installs the update.tar it was made for, one time, and then it's gone. The steps in "install" are those of `flash` in Q2 Pod's own
# tools/q2remote.py (GPL-3.0, github.com/DiamondBond/q2-pod), which does the same as TF card update in the player's menu.
HELPER, LOG = ".daptimizer", ".daptimizer-log"
# The Q2's recovery system writes these two to the player when it finds them in this folder. It doesn't check them, so "put" does.
UNPACKED, PARTS = "recovery-update", {"rootfs.squashfs": 75 << 20, "xImage": 6 << 20}  # with the room the player has for each
SCRIPTS = {
    # Q2 Pod waits for this one, so it only starts the other, from memory: the card must be free to go again.
    "run": """#!/bin/sh
[ -e /tmp/q2-daptimizer ] && exit 0
d=${Q2_APP_DIR:-/mnt/mmc/.daptimizer}
w=/tmp/daptimizer-install
mkdir -m 700 $w || exit 0
cp "$d/q2-daptimizer" $w/install && cp "$d/request" $w/request || { rm -rf $w; exit 0; }
setsid /bin/sh $w/install </dev/null >$w/log 2>&1 &
""",
    # "request" holds the update's SHA-256, then the MD5 of its two parts
    "q2-daptimizer": """#!/bin/sh
w=/tmp/daptimizer-install
card=/mnt/mmc
echo $$ >/tmp/q2-daptimizer
c=
# long steps wait in the background, so the script can stop at once when the computer takes the card
long() { "$@" & c=$!; wait $c; }
# each step is noted on the card, so it can be read there how far this came. The player's restart clears everything else
say() { echo "$(date '+%F %T') $*" >>$card/.daptimizer-log; sync; }
end() { [ "$c" ] && kill $c 2>/dev/null; [ "$1" ] && say "stopped: $1"; rm -rf $w /tmp/q2-daptimizer; exit 1; }
undo() { [ "$c" ] && kill $c 2>/dev/null && wait $c; cd /; rm -rf $card/recovery-update $card/firmware_v20.info; sync; end "$1"; }
trap end TERM INT HUP
rm -rf $card/.daptimizer
sync
[ -e $card/.daptimizer ] && end
b=$(tr -dc 0-9 </sys/devices/i2c-0/0-0062/cw2015_capacity)
say "started, battery $b"
[ "$b" -ge 16 ] || end "the battery is too low"
[ -c /dev/mtd6 ] || end "this player is different"
long sha256sum $card/update.tar >$w/sum
[ "$(cut -d ' ' -f 1 $w/sum)" = "$(head -n 1 $w/request)" ] || end "update.tar is damaged"
say "unpacking"
trap undo TERM INT HUP
cd $card && rm -rf recovery-update firmware_v20.info && long tar xf update.tar && sync || undo "update.tar does not unpack"
echo 3 >/proc/sys/vm/drop_caches
long md5sum recovery-update/xImage recovery-update/rootfs.squashfs >$w/sum
[ "$(cat $w/sum)" = "$(tail -n +2 $w/request)" ] || undo "the unpacked update is damaged"
rm -f firmware_v20.info
sync
trap '' TERM INT HUP
flash_erase /dev/mtd6 0 1 && printf '%-256s' ota:kernel2 | nandwrite -s 0 -p /dev/mtd6 - || undo "the player could not be told to install"
say "restarting to install, flag $(dd if=/dev/mtd6 bs=2048 count=1 2>/dev/null | head -c 11)"
cd /
sync
sleep 1
reboot
""",
    "q2app": "name=Install firmware\nrow=library\nwifi=1\nroot=1\n",  # last: without it the others do nothing
}


def choice_of(req):
    """(player, the firmware to install, how it's installed over what's on the player now)."""
    player = next(p for p in pl.players() if p["id"] == req["model"])
    fw = next(c for c in player["firmware"]["choices"] if c["id"] == req["choice"])
    way = next((w for w in fw["ways"] if not w.get("from") or req.get("now") in w["from"]), None)
    if not way:
        raise q.Halt(player["firmware"].get("stuck") or f"{fw['name']} can't be installed over what's on this player now.")
    return player, fw, way


# ---------- downloading ----------
class Follow(urllib.request.HTTPRedirectHandler):
    """Notes the version in the addresses a download goes through, and never leaves a secure connection."""
    version = ""

    def redirect_request(self, req, fp, code, msg, headers, url):
        if not url.startswith("https://"):
            raise q.Halt("The download was sent to an address that isn't secure, so it stopped.")
        if m := re.search(r"/releases/download/v?([^/]+)/", url):
            self.version = m[1]
        return super().redirect_request(req, fp, code, msg, headers, url)


def download(url, name):
    """(contents, version) of a file, held in memory until it has been checked."""
    follow, out = Follow(), io.BytesIO()
    ask = urllib.request.Request(url, headers={"User-Agent": "daptimizer/1.0"})
    with urllib.request.build_opener(follow).open(ask, timeout=30) as r:
        total = int(r.headers.get("Content-Length") or 0)
        if not follow.version and (m := re.search(r"filename=\S*?-v?(\d[\d.]*\d)\.\w+", r.headers.get("Content-Disposition") or "")):
            follow.version = m[1]
        while c := r.read(1 << 18):
            if q.STOP.is_set():
                raise q.Halt("Stopped. Nothing was changed.")
            out.write(c)
            if out.tell() > BIGGEST:
                raise q.Halt("The download is far larger than a firmware should be, so it stopped.")
            q.progress(f"Downloading {name}", out.tell(), total)
    if total and out.tell() != total:
        raise q.Halt("The download was cut short. Try again.")
    return out.getvalue(), follow.version


def get(req):
    player, fw, way = choice_of(req)
    if not fw.get("get"):
        raise q.Halt(f"{fw['name']} can't be downloaded from here. Get it from its page, then choose the file.")
    try:
        data, version = download(fw["get"], fw["name"])
        said = q.fetch(fw["sums"]).decode("utf-8", "replace").lower() if fw.get("sums") else None
    except (urllib.error.URLError, TimeoutError, ConnectionError) as x:
        raise q.Halt(f"{fw['name']} couldn't be downloaded ({getattr(x, 'reason', None) or x}). Check your internet connection, or get it from its page and choose the file.")
    if said is not None and hashlib.sha256(data).hexdigest() not in said:
        raise q.Halt("The download doesn't match the checksum its maker lists, so it wasn't kept. Try again later, or get it from its page.")
    ready(player, fw, way, data, "", version, bool(said))


def check(req):
    player, fw, way = choice_of(req)
    path = Path(req["file"])
    if path.stat().st_size > BIGGEST:
        raise q.Halt(f"{path.name} is too large to be a firmware for this player.")
    q.progress("Checking the file")
    ready(player, fw, way, path.read_bytes(), path.name, "", False)


# ---------- checking ----------
def unpack(data, name, kind, want):
    """(contents, name) of the firmware file in a download, which is sometimes packed in a .zip or .rar."""
    fits = lambda n: re.fullmatch(FILES[kind], n.replace("\\", "/").split("/")[-1], re.I) and "__MACOSX" not in n
    def pick(names):
        l = [n for n in names if fits(n)]
        l = [n for n in l if want and n.split("/")[-1].casefold() == want.casefold()] or l
        if len(l) != 1:
            raise q.Halt("There's no firmware for this player in that file." if not l else "There are several firmware files in there. Unpack it and choose the right one.")
        return l[0]
    if data[:4] == b"PK\x03\x04":
        with zipfile.ZipFile(io.BytesIO(data)) as z:
            n = pick(z.namelist())
            if z.getinfo(n).file_size > BIGGEST:
                raise q.Halt("The firmware in there is too large for this player.")
            return z.read(n), n.split("/")[-1]
    if data[:4] == b"Rar!":
        tool = next((t for t in ("/usr/bin/tar" if sys.platform == "darwin" else "", os.path.expandvars(r"%SystemRoot%\System32\tar.exe"), shutil.which("bsdtar")) if t and os.path.isfile(t)), None)
        sorry = q.Halt("This .rar file can't be opened here. Unpack it with another program first, then choose the file inside.")
        if not tool:
            raise sorry
        KEEP.mkdir(parents=True, exist_ok=True)
        rar = KEEP / "packed.rar"
        try:
            rar.write_bytes(data)
            run = lambda *a: subprocess.run([tool, *a], capture_output=True, timeout=120, **host.QUIET)
            names = run("-tf", str(rar))
            if names.returncode:
                raise sorry
            n = pick(names.stdout.decode("utf-8", "replace").splitlines())
            got = run("-xOf", str(rar), n)
            if got.returncode or not got.stdout:
                raise sorry
            return got.stdout, n.split("/")[-1]
        finally:
            host.discard(rar)
    return data, name


def shanling(data, player):
    """(version, whether it says it's for this player). These updates name their player and list a checksum for each file inside."""
    try:
        with tarfile.open(fileobj=io.BytesIO(data), mode="r:") as t:
            inside = {m.name.removeprefix("./"): m for m in t.getmembers() if m.isfile()}
            info = next((m for n, m in inside.items() if re.fullmatch(r"firmware\w*\.info", n)), None)
            if not info:
                if not any(n.startswith("recovery-update/") for n in inside):
                    raise q.Halt("This isn't a firmware update for this player.")
                return "", False
            lines = [l.strip() for l in t.extractfile(info).read(65536).decode("utf-8", "replace").splitlines() if l.strip()]
            made = lines[0] if lines else ""
            if " ".join(made.split()).casefold() != player["name"].casefold():
                raise q.Halt(f"This firmware is for the {sync.one_line(made) or 'wrong player'}, not the {player['name']}. Installing it could stop your player from starting, so the app won't copy it.")
            sums = [m.groups() for l in lines if (m := re.fullmatch(r"([0-9a-fA-F]{32})\s+\*?(\S.*)", l))]
            if not sums or any(n not in inside or hashlib.md5(t.extractfile(inside[n]).read()).hexdigest() != s.lower() for s, n in sums):
                raise q.Halt("The firmware is damaged: a part of it doesn't match its own checksum. Download it again.")
            return sync.one_line(lines[1], 40) if len(lines) > 1 and not re.match(r"[0-9a-fA-F]{32}\s", lines[1]) else "", True
    except (tarfile.TarError, EOFError):
        raise q.Halt("This isn't a firmware update for this player, or the download is damaged.")


def _table():
    for i in range(256):
        c = i << 24
        for _ in range(8):
            c = (c << 1 ^ 0x04C10DB7 if c & 0x80000000 else c << 1) & 0xFFFFFFFF
        yield c


def rockchip(data):
    """("", whether it says it's for the DAP Neo). Many players have this chip, and only Fosi's own firmware and what's made from it say more."""
    if data[16:24] != b"Rockchip" or b"RKnanoFW" not in data[:1024]:
        raise q.Halt("This isn't a firmware file for this player.")
    table, c = list(_table()), 0
    for b in memoryview(data)[:-4]:
        c = (c << 8 & 0xFFFFFFFF) ^ table[c >> 24 ^ b]
    if c != int.from_bytes(data[-4:], "little"):
        raise q.Halt("The firmware is damaged: it doesn't match its own checksum. Download it again.")
    return "", "Fosi Audio DAP Neo".encode("utf-16-le") in data


def ready(player, fw, way, data, name, version, listed):
    """Checks a firmware and keeps it for "put". `listed` is when it matched the checksum its maker lists."""
    q.progress("Checking the firmware")
    kind = player["firmware"]["kind"]
    data, name = unpack(data, name, kind, way.get("name"))
    if kind == "shanling":
        found, sure = shanling(data, player)
    else:
        found, sure = rockchip(data)
        sure = sure or listed
        if m := re.fullmatch(r"DP3_V(\d+)\.img", name, re.I):
            found = ".".join(m[1])
    if not (way.get("keep") and re.fullmatch(way["keep"], name, re.I)):
        name = way["name"]
    folder = KEEP / fw["id"]
    shutil.rmtree(folder, ignore_errors=True)  # only this app's own downloads are in there
    folder.mkdir(parents=True)
    (folder / name).write_bytes(data)
    q.emit(type="ready", path=str(folder / name), name=name, version=version or found, bytes=len(data), sha=hashlib.sha256(data).hexdigest(), sure=sure)


# ---------- copying ----------
def drives(library, to):
    """Where a firmware can go: memory cards, or the small drive inside the player."""
    out = []
    test = os.environ.get("DAPTIMIZER_TEST_CARD")
    for p in host.mounts():
        if to == "card":
            c = sync.read_card(p, library)
            if c:
                out.append({k: c[k] for k in ("id", "name", "path", "free", "locked", "tag", "looks")})
            continue
        mine = str(p) == os.environ.get("DAPTIMIZER_TEST_PLAYER")
        if test and not mine:
            continue  # a test never sees a real player
        d = host.drive(p)
        if d and d["fs"] in ("exfat", "msdos") and (mine or (not d["image"] and d["name"].strip().casefold() == to.casefold())):
            out.append({"id": re.sub(r"[^\w-]", "_", d["id"]), "name": d["name"], "path": str(p), "free": host.space(p)[0], "locked": not d["writable"], "tag": None, "looks": None})
    return out


def unpacked(data):
    """The two parts of a Q2 update, or None if it isn't one the player can install without its menu."""
    try:
        with tarfile.open(fileobj=io.BytesIO(data), mode="r:") as t:
            inside = {m.name: m for m in t.getmembers() if m.isfile()}
            if any(n not in inside for n in [*(f"{UNPACKED}/{p}" for p in PARTS), "firmware_v20.info"]):
                return None
            parts = {p: t.extractfile(inside[f"{UNPACKED}/{p}"]).read() for p in PARTS}
    except (tarfile.TarError, EOFError):
        return None
    kernel, system = parts["xImage"], parts["rootfs.squashfs"]
    whole = kernel[:4] == b"\x27\x05\x19\x56" and int.from_bytes(kernel[12:16], "big") + 64 <= len(kernel) and system[:4] == b"hsqs" and int.from_bytes(system[40:48], "little") <= len(system)
    return parts if whole and all(len(d) <= PARTS[p] for p, d in parts.items()) else None


def request(data, parts):
    """What the helper compares the update with."""
    return f"{hashlib.sha256(data).hexdigest()}\n" + "".join(f"{hashlib.md5(parts[p]).hexdigest()}  {UNPACKED}/{p}\n" for p in ("xImage", "rootfs.squashfs"))


def clear(folder):
    """Takes an unpacked update away again, and nothing else that may be in its folder."""
    for p in PARTS:
        (folder / p).unlink(missing_ok=True)
        sync.drop_stub(folder / p)
    if folder.is_dir():
        folder.rmdir()
        sync.drop_stub(folder)


def lay_out(top, parts):
    """Puts the unpacked update on the card, under its real name only when it's all there."""
    made = top / ".daptimizer-unpacked"
    size = 1 << 20
    try:
        clear(made)
        for p, d in parts.items():
            def pieces():
                for i in range(0, len(d), size):
                    q.progress("Unpacking the firmware on the card", i, len(d))
                    yield d[i:i + size]
                q.progress("Reading it back to make sure it's right")
            sync.put(made / p, pieces(), time.time(), True)
        os.rename(made, top / UNPACKED)
        sync.drop_stub(made)
    except BaseException:
        clear(made)
        raise


def put(library, req):
    q.only_one()
    player, fw, way = choice_of(req)
    source, kind = Path(req["file"]), player["firmware"]["kind"]
    if source.parent != KEEP / fw["id"] or not source.is_file():
        raise q.Halt("The firmware isn't ready any more. Download or choose it again.")
    data = source.read_bytes()
    if hashlib.sha256(data).hexdigest() != req["sha"]:
        raise q.Halt("The firmware changed since it was checked. Download or choose it again.")
    d = next((d for d in drives(library, way["to"]) if d["path"] == req["card"] and d["id"] == req["id"]), None)
    if not d:
        raise q.Halt("The drive was disconnected or changed, so nothing was copied. Connect it and try again.")
    if d["locked"]:
        raise q.Halt(f"{d['name']} is read-only, so nothing can be copied to it. {host.REPAIR}")
    other = next((m for m in ((d["tag"] or {}).get("model"), d["looks"]) if m and m != player["id"]), None)
    if other:
        name = next((p["name"] for p in pl.players() if p["id"] == other), "another player")
        raise q.Halt(f"This card belongs to a {name}, and this firmware is for the {player['name']}. Nothing was copied. If the card has moved to this player, unlink it from the other DAP first.")
    top = Path(d["path"])
    there = [n for n in sorted(os.listdir(top)) if re.fullmatch(FILES[kind], n, re.I) and (top / n).is_file()]
    buttons = bool(player["firmware"].get("buttons"))  # this player can also be updated with its buttons
    if buttons and (top / UNPACKED).exists():
        there = sorted([*there, UNPACKED])
    if there and sorted(req.get("replace") or []) != there:
        q.emit(type="there", files=there)  # the player might take the wrong one, so the person is asked first
        return
    if UNPACKED in there and any(n not in PARTS and not n.startswith("._") and n != ".DS_Store" for n in os.listdir(top / UNPACKED)):
        raise q.Halt(f"The {UNPACKED} folder on {d['name']} holds other files too. Move it off the card, then try again.")
    parts = unpacked(data) if buttons else None
    need = len(data) * (2 if parts else 1) + (SPARE if way["to"] == "card" else 1_000_000)
    if d["free"] < need:
        raise q.Halt(f"{d['name']} needs about {-(-need // 1_000_000)} MB free for this, and has {d['free'] // 1_000_000} MB. Nothing was copied.")
    size = 1 << 20

    def pieces():
        for i in range(0, len(data), size):
            q.progress(f"Copying {source.name}", i, len(data))
            yield data[i:i + size]
        q.progress("Reading it back to make sure it's right")

    dest, helper = top / source.name, top / HELPER
    (top / LOG).unlink(missing_ok=True)
    shutil.rmtree(helper, ignore_errors=True)  # one left from an earlier update was made for another file
    if helper.exists():
        raise q.Halt(f"{d['name']} still holds a part of an earlier update that can't be removed. Nothing was copied. {host.REPAIR}")
    if UNPACKED in there:
        (top / UNPACKED / ".DS_Store").unlink(missing_ok=True)
        clear(top / UNPACKED)
    try:
        sync.put(dest, pieces(), time.time(), True)
    except sync.Stopped:
        raise q.Halt("Stopped. No firmware was copied.")
    for n in there:
        if n not in (UNPACKED, source.name) and n.casefold() != source.name.casefold():
            (top / n).unlink()
            sync.drop_stub(top / n)
    if parts:
        try:
            lay_out(top, parts)
        except (OSError, RuntimeError, sync.Stopped):  # the player's menu still works
            parts = None
    itself = request(data, parts) if parts and way.get("itself") and source.name == "update.tar" else None
    if itself:
        try:
            for n, text in {"request": itself, **SCRIPTS}.items():
                sync.put(helper / n, [text.encode()], time.time(), True)
        except (OSError, RuntimeError, sync.Stopped):  # the firmware is there, so it can still be started on the player
            shutil.rmtree(helper, ignore_errors=True)
            itself = None
    host.flush()
    q.emit(type="copied", name=source.name, drive=d["name"], steps=way["itself" if itself else "steps"], menu=way["steps"], itself=bool(itself), buttons=bool(parts))


def main():
    a = argparse.ArgumentParser()
    a.add_argument("folder")
    a.add_argument("do", choices=["get", "check", "drives", "put"])
    a.add_argument("--list", required=True)
    opt = a.parse_args()
    q.JSON = True

    def listen():
        sys.stdin.readline()
        q.STOP.set()

    threading.Thread(target=listen, daemon=True).start()
    req = {}
    try:
        req = json.loads(Path(opt.list).read_text(encoding="utf-8"))
        library = host.full(opt.folder or "/")
        if opt.do == "drives":
            q.emit(type="drives", drives=drives(library, choice_of(req)[2]["to"]))
        elif opt.do == "put":
            put(library, req)
        else:
            (get if opt.do == "get" else check)(req)
    except q.Halt as x:
        q.emit(type="error", text=str(x))
    except Exception as x:
        if req.get("card") and not host.mounted(req["card"]):
            text = "The drive was disconnected, so the firmware wasn't copied. Connect it and try again."
        elif q.disk_full(x):
            text = "There isn't enough room, so it stopped."
        else:
            text = f"Something unexpected happened: {x}"
        q.emit(type="error", text=text)
    sys.stdout.flush()
    os._exit(0)


if __name__ == "__main__":
    main()
