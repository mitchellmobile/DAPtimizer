#!/usr/bin/env -S uv run --quiet --script
# /// script
# requires-python = ">=3.10"
# dependencies = ["mutagen>=1.47", "pillow>=11"]
# ///
"""DAPtimizer: get a music library ready for a digital audio player.

  daptimizer.py "/path/to/music"            preview only, changes nothing
  daptimizer.py "/path/to/music" --apply    do it
  daptimizer.py "/path/to/music" --undo     put back what the last run changed

  Covers   finds a missing cover online, puts it in every song, and makes pictures
           standard JPEGs that fit the player (--size). Originals go in the Artwork folder.
  Artist   "Lil Wayne feat. Drake" becomes "Lil Wayne" (--feat on brings it back).
  Volume   adds ReplayGain song and album tags (-18 LUFS). The sound is never changed.

It works on a library on the computer or an external drive. It refuses a player and its card.
"""
import argparse, array, base64, collections, concurrent.futures as cf, datetime, difflib, errno
import hashlib, io, itertools, json, math, os, re, shutil, struct, subprocess, sys, threading, time
import unicodedata, urllib.error, urllib.parse, urllib.request, uuid
from pathlib import Path

import mutagen
from mutagen.aiff import AIFF
from mutagen.apev2 import APEBinaryValue, APETextValue
from mutagen.asf import ASF, ASFByteArrayAttribute, ASFUnicodeAttribute
from mutagen.dsdiff import DSDIFF
from mutagen.dsf import DSF
from mutagen.flac import FLAC, Picture
from mutagen.id3 import APIC, TALB, TCON, TDRC, TIT2, TPE1, TRCK, TXXX
from mutagen.monkeysaudio import MonkeysAudio
from mutagen.mp3 import MP3
from mutagen.mp4 import MP4, MP4Cover, MP4FreeForm
from mutagen.oggopus import OggOpus
from mutagen.wave import WAVE
from PIL import Image, ImageOps

sys.path.insert(0, str(Path(__file__).resolve().parent))
import host
from host import CACHE, SUPPORT, why_locked

# DAPTIMIZER_TEST_STATE exists so the program can be tested without touching real undo data.
STATE = Path(os.environ.get("DAPTIMIZER_TEST_STATE") or SUPPORT / "DAPtimizer")
KINDS = {".flac": FLAC, ".mp3": MP3, ".m4a": MP4, ".wav": WAVE, ".aiff": AIFF, ".aif": AIFF, ".ogg": mutagen.File,
         ".opus": OggOpus, ".ape": MonkeysAudio, ".dsf": DSF, ".dff": DSDIFF, ".wma": ASF}
UNSUPPORTED = {".m4b", ".m4p", ".aac", ".wv", ".tta", ".mpc", ".tak", ".mka", ".oga", ".spx", ".mp2", ".ac3", ".dts", ".caf"}
UNFINISHED = (".part", ".crdownload", ".!qb", ".download")
COVER_NAMES = ["cover", "folder", "front", "albumart", "album", "artwork"]  # names players look for
COVER_EXTS = [".jpg", ".jpeg", ".png", ".webp"]
RG = ["replaygain_track_gain", "replaygain_track_peak", "replaygain_album_gain", "replaygain_album_peak"]
MAIN_TAGS = {"title", "artist", "album", "albumartist", "album artist", "tracknumber", "discnumber", "genre"}
NUMBERS = {"discnumber", "disctotal", "totaldiscs", "tracknumber", "tracktotal", "totaltracks"}
YEARS = ["originalyear", "originaldate", "date", "year"]  # in the order they're shown
FULL = "fullartist"  # where the name with its guests is kept while they are hidden
TARGET = -18.0
OFF_SPEC = {"ASPI", "EQU2", "RVA2", "SEEK", "SIGN", "TDEN", "TDRL", "TDTG", "TMOO", "TPRO", "TSOA", "TSOP", "TSOT", "TSST"}  # newer tags that programs also put in ID3v2.3
DISC = re.compile(r"^(?:cd|disc|disk|volume|vol\.?)\s*(?:\d+|one|two|three|four|five|six)\b", re.I)
DISC_IN_TITLE = re.compile(r"^(.*?\S)\s*(?:[-–,:]\s*)?[\(\[]?\b(?:cd|disc|disk)\s*\.?#?\s*(\d{1,2}|one|two|three|four|five|six)\b(?:\s*(?:of|/)\s*\d+)?[\)\]]?(?:\s*[-–:]\s*[^-–:]+)?$", re.I)
NUMBER_IN_TITLE = re.compile(r"^(.*?\S)\s*[\(\[](\d{1,2})(?:\s*(?:of|/)\s*\d+)?[\)\]]$", re.I)
FEAT = re.compile(r"\s*[,;]?\s*[\(\[]?\s*(?:(?<!\blittle )\b(?:(?:feat|ft)\.\s*|(?:feat|ft|featuring)\s+)|(?<=\s)[fw]/\s*)(?=\S).*$", re.I)
PLAYER_FILES = {"_explaylist_data", ".q2", ".coverflow", ".downpic", ".scrobbler.log", ".sldp", ".echo", ".rockbox"}
_beside = Path(__file__).resolve().parent / host.FFMPEG_NAME
FFMPEG = str(_beside) if _beside.is_file() else shutil.which("ffmpeg") or host.FFMPEG_ELSEWHERE
JSON = False  # True when the app is running this and reading its output
STOP = threading.Event()
FULL_DISK = "Your disk is full, so it stopped. Songs already updated are fine. Free up some space and run it again."


class Halt(Exception):
    """Something that has to stop the whole run, in words a person can act on."""


def disk_full(x):
    while x is not None:
        if host.drive_full(x) or any(getattr(a, "errno", None) == errno.ENOSPC for a in getattr(x, "args", ())):
            return True
        x = x.__cause__ or x.__context__
    return False


# ---------- reading and writing tags, the same way for every format ----------
def riff_info(path):
    """Tags in a WAV's INFO list, so adding ID3 tags does not hide them."""
    out, names = [], {b"INAM": TIT2, b"IART": TPE1, b"IPRD": TALB, b"ITRK": TRCK, b"IPRT": TRCK, b"ICRD": TDRC, b"IGNR": TCON}
    with open(path, "rb") as f:
        if f.read(12)[8:] != b"WAVE":
            return out
        while len(h := f.read(8)) == 8:
            size = struct.unpack("<I", h[4:])[0]
            if h[:4] != b"LIST" or size > 1_000_000:
                f.seek(size + size % 2, 1)
                continue
            d = f.read(size + size % 2)
            i = 4 if d[:4] == b"INFO" else len(d)
            while i + 8 <= len(d):
                n = struct.unpack("<I", d[i + 4:i + 8])[0]
                text = d[i + 8:i + 8 + n].split(b"\0")[0]
                if d[i:i + 4] in names and text:
                    try:
                        text = text.decode("utf-8")
                    except UnicodeDecodeError:
                        text = text.decode("latin-1")
                    out.append(names[d[i:i + 4]](encoding=1, text=[text]))
                i += 8 + n + n % 2
    return out


class Track:
    NAMES = {"mp4": {"artist": "\xa9ART", "albumartist": "aART", "album": "\xa9alb", "discnumber": "disk", "tracknumber": "trkn",
                     "title": "\xa9nam", "genre": "\xa9gen", "date": "\xa9day"},
             "id3": {"artist": "TPE1", "albumartist": "TPE2", "album": "TALB", "discnumber": "TPOS", "tracknumber": "TRCK",
                     "title": "TIT2", "genre": "TCON", "date": "TDRC", "originaldate": "TDOR"},
             "ape": {"artist": "Artist", "albumartist": "Album Artist", "album": "Album", "discnumber": "Disc", "tracknumber": "Track",
                     "title": "Title", "genre": "Genre", "date": "Year"},
             "asf": {"artist": "Author", "albumartist": "WM/AlbumArtist", "album": "WM/AlbumTitle", "discnumber": "WM/PartOfSet", "tracknumber": "WM/TrackNumber",
                     "title": "Title", "genre": "WM/Genre", "date": "WM/Year"}}

    def __init__(self, path):
        self.path = Path(path)
        self.kind = self.path.suffix.lower()
        self.f = KINDS[self.kind](self.path)
        if self.f is None:
            raise ValueError("not a music file")
        self.opus = isinstance(self.f, OggOpus)
        self.family = {".mp3": "id3", ".wav": "id3", ".aiff": "id3", ".aif": "id3", ".dsf": "id3", ".dff": "id3",
                       ".m4a": "mp4", ".ape": "ape", ".wma": "asf"}.get(self.kind, "vorbis")
        self.v2 = 3
        if self.f.tags is None:
            self.f.add_tags()
            if self.kind == ".wav":
                for frame in riff_info(self.path):
                    self.f.tags.add(frame)
        elif self.family == "id3":
            self.v2 = 4 if self.f.tags.version[1] == 4 else 3
        self.length = getattr(self.f.info, "length", 0) or 0

    def save(self):
        if self.family == "id3":  # keep the file's own tag version, since some players only read 2.3
            if self.v2 == 3:  # 2.3 has its own tags for the date and the people, and mutagen reads them as the 2.4 ones
                t = self.f.tags
                extra = [fr for k, fr in t.items() if k[:4] in OFF_SPEC]
                t.update_to_v23()
                for fr in extra:
                    t.add(fr)
            self.f.save(v2_version=self.v2)
        else:
            self.f.save()

    def get(self, key):
        """Text values of a tag as a list, or [] if it is missing."""
        t = self.f.tags
        if self.opus and key in RG:  # Opus has its own tags, against -23 LUFS, and none for peaks
            if key.endswith("peak"):
                return ["n/a"]
            v = t.get("r128_track_gain" if "track" in key else "r128_album_gain")
            return [f"{int(v[0]) / 256 + 5:.2f} dB"] if v and re.fullmatch(r"-?\d+", v[0].strip()) else []
        if self.family == "vorbis":
            return list(t.get(key, []))
        name = self.NAMES[self.family].get(key)
        if self.family == "mp4":
            if name in ("disk", "trkn"):  # pairs of numbers: "2/3", or "2" when the total isn't known
                return ["/".join(str(n) for n in v if n) for v in t.get(name, []) if v[0]]
            if name:
                return list(t.get(name, []))
            return [bytes(v).decode("utf-8", "replace") for n in t if n.lower() == "----:com.apple.itunes:" + key for v in t[n]]
        if self.family == "id3":
            if name:
                return [str(v) for v in t[name].text] if name in t else []
            return [str(v) for fr in t.getall("TXXX") if fr.desc.lower() == key for v in fr.text]
        if self.family == "ape":
            v = t.get(name or key) or (t.get("AlbumArtist") if key == "albumartist" else None)
            return list(v) if isinstance(v, APETextValue) else []
        return list(dict.fromkeys(str(v) for n in t.keys() if n.lower() == (name or key).lower() for v in t[n]))

    def set(self, key, values):
        t = self.f.tags
        if self.opus and key in RG:
            if key.endswith("gain"):
                k = "R128_TRACK_GAIN" if "track" in key else "R128_ALBUM_GAIN"
                if values:
                    t[k] = [str(round((float(values[0].split()[0]) - 5) * 256))]
                elif k in t:
                    del t[k]
            return
        name = self.NAMES.get(self.family, {}).get(key)
        if self.family == "vorbis":
            if values:
                t[key.upper()] = values
            elif key in t:
                del t[key]
        elif self.family == "mp4":
            if name in ("disk", "trkn"):
                values = [tuple((*map(int, re.findall(r"\d+", v)), 0, 0)[:2]) for v in values]
            if name:
                if values:
                    t[name] = values
                elif name in t:
                    del t[name]
                return
            for n in [n for n in t if n.lower() == "----:com.apple.itunes:" + key]:
                del t[n]
            if values:
                t["----:com.apple.iTunes:" + key] = [MP4FreeForm(v.encode()) for v in values]
        elif self.family == "id3":
            if name:
                t.setall(name, [getattr(mutagen.id3, name)(encoding=1, text=values)] if values else [])
                return
            for n in [n for n, fr in t.items() if n.startswith("TXXX") and fr.desc.lower() == key]:
                del t[n]
            if values:  # plain text where possible, which every player reads
                t.add(TXXX(encoding=0 if "".join(values).isascii() else 1, desc=key.upper(), text=values))
        else:
            for n in [n for n in t.keys() if n.lower() == (name or key).lower()]:
                del t[n]
            if values:
                t[name or key] = values if self.family == "ape" else [ASFUnicodeAttribute(v) for v in values]

    # Some small players (the Echo Mini) can't read UTF-8 ID3 text, and lose the main tags of
    # FLAC and OGG files, or restart, when a very long tag is stored ahead of them.
    def untidy(self):
        t = self.f.tags
        if self.family == "id3":
            return any(k[0] == "T" and getattr(fr, "encoding", 0) == 3 for k, fr in t.items())
        if self.family != "vorbis":
            return False
        long = False
        for k, v in t:
            if k.lower() in MAIN_TAGS and long:
                return True
            long = long or len(v.encode("utf-8", "replace")) >= 128
        return False

    def layout(self):
        """How the tags are stored now, so undo can put that back."""
        t = self.f.tags
        if self.family == "id3":
            return [k for k, fr in t.items() if getattr(fr, "encoding", 0) == 3]
        return [k for k, _ in t] if self.family == "vorbis" else []

    def tidy(self):
        t = self.f.tags
        if self.family == "id3":
            for k, fr in t.items():
                if k[0] == "T" and getattr(fr, "encoding", 0) == 3:
                    fr.encoding = 1
        else:
            t[:] = sorted(t, key=lambda x: x[0].lower() not in MAIN_TAGS)  # keeps the order within each half

    def restore_layout(self, old):
        t = self.f.tags
        if self.family == "id3":
            for k in old:
                if k in t and hasattr(t[k], "encoding"):
                    t[k].encoding = 3
        elif self.family == "vorbis":
            left, out = list(t), []
            for k in old:
                i = next((i for i, x in enumerate(left) if x[0].lower() == k.lower()), None)
                if i is not None:
                    out.append((k, left.pop(i)[1]))
            t[:] = out + left

    def pics(self):
        """Embedded pictures as (type, bytes); type 3 is the front cover."""
        t = self.f.tags
        if isinstance(self.f, FLAC):
            return [(p.type, p.data) for p in self.f.pictures]
        if self.family == "vorbis":
            out = []
            for v in t.get("metadata_block_picture", []):
                try:
                    p = Picture(base64.b64decode(v))
                    out.append((p.type, p.data))
                except Exception:
                    pass
            return out
        if self.family == "mp4":
            return [(3 if i == 0 else 0, bytes(c)) for i, c in enumerate(t.get("covr", []))]
        if self.family == "id3":
            return [(int(p.type), p.data) for p in t.getall("APIC")]
        if self.family == "ape":
            return [(3 if "front" in n.lower() else 4 if "back" in n.lower() else 0, t[n].value.split(b"\0", 1)[-1])
                    for n in t.keys() if n.lower().startswith("cover art") and isinstance(t[n], APEBinaryValue)]
        out = []
        for v in t.get("WM/Picture", []):
            d = v.value
            try:
                i = 5
                for _ in range(2):  # skip the type and description
                    while d[i:i + 2] != b"\0\0":
                        i += 2
                    i += 2
                out.append((d[0], d[i:i + struct.unpack("<I", d[1:5])[0]]))
            except Exception:
                pass
        return out

    def set_pics(self, pics):
        t = self.f.tags
        if self.family == "vorbis":
            blocks = []
            for typ, data in pics:
                p = Picture()
                p.type, p.data, p.mime = typ, data, mime(data)
                try:
                    p.width, p.height, p.depth = *Image.open(io.BytesIO(data)).size, 24
                except Exception:
                    pass
                blocks.append(p)
            if isinstance(self.f, FLAC):
                self.f.clear_pictures()
                for p in blocks:
                    self.f.add_picture(p)
            elif blocks:
                t["METADATA_BLOCK_PICTURE"] = [base64.b64encode(p.write()).decode() for p in blocks]
            elif "metadata_block_picture" in t:
                del t["metadata_block_picture"]
        elif self.family == "mp4":
            t["covr"] = [MP4Cover(d, MP4Cover.FORMAT_PNG if mime(d) == "image/png" else MP4Cover.FORMAT_JPEG) for _, d in pics]
        elif self.family == "id3":
            t.delall("APIC")
            for i, (typ, d) in enumerate(pics):
                t.add(APIC(encoding=0, mime=mime(d), type=typ, desc="" if i == 0 else str(i), data=d))
        elif self.family == "ape":
            for n in [n for n in t.keys() if n.lower().startswith("cover art")]:
                del t[n]
            for i, (typ, d) in enumerate(pics):
                name = {3: "Cover Art (Front)", 4: "Cover Art (Back)"}.get(typ, "Cover Art (Other)")
                t[name if name not in t else f"Cover Art ({i})"] = APEBinaryValue(b"cover.jpg\0" + d)
        else:
            t["WM/Picture"] = [ASFByteArrayAttribute(struct.pack("<BI", typ, len(d)) + (mime(d) + "\0\0").encode("utf-16-le") + d) for typ, d in pics]


def mime(data):
    return "image/png" if data[:4] == b"\x89PNG" else "image/webp" if data[8:12] == b"WEBP" else "image/jpeg"


def sha(data):
    return hashlib.sha1(data).hexdigest()


def main_artist(names, album_artist=""):
    """The artist without guests: "A feat. B" -> "A". "A & B" is only cut when the album is by A alone."""
    names = [n for n in (FEAT.sub("", x).strip() or x.strip() for x in names) if n]
    a = album_artist.strip()
    if a and names:
        if re.match(re.escape(a) + r"\s*(?:[,;/&+]|\b(?:x|with|and|vs\.?)\s)", names[0], re.I):
            return [names[0][:len(a)]]
        if len(names) > 1 and names[0].casefold() == a.casefold():
            return names[:1]
    return names


# ---------- pictures ----------
SEEN = {}


def inspect(data):
    """(longest side, is it a standard color JPEG), or None if unreadable."""
    h = sha(data)
    if h not in SEEN:
        try:
            im = Image.open(io.BytesIO(data))
            SEEN[h] = max(im.size), im.format == "JPEG" and im.mode == "RGB" and not im.info.get("progressive")
        except Exception:
            SEEN[h] = None
    return SEEN[h]


class Facts(dict):
    """What was read from each song and picture of a library, so checking it again only reads the files that changed."""
    VERSION = 1  # goes up when Song or Pic reads something else or differently

    def __init__(self, library):
        self.store, self.new = CACHE / f"facts-{sha(str(library).encode())[:10]}.json", {}
        self.fresh = False  # whether anything had to be read
        try:
            old = json.loads(self.store.read_text(encoding="utf-8"))
            super().__init__(old["files"] if old["v"] == self.VERSION else {})
        except Exception:
            super().__init__()

    def of(self, path, read):
        """The facts about a file: what `read` returns, or what it returned when the file was the same."""
        st = os.stat(path)
        stamp, key = [st.st_mtime_ns, st.st_size], str(path)
        if key not in self or self[key][0] != stamp:
            self[key], self.fresh = [stamp, read()], True
        self.new[key] = self[key]
        return self.new[key][1]

    def changed(self):
        return self.fresh or len(self.new) != len(self)

    def keep(self):
        try:
            write_file(self.store, json.dumps({"v": self.VERSION, "files": self.new}).encode())
        except (OSError, RuntimeError, Halt):
            pass  # everything is read again next time


FACTS = None  # only while the app checks the library. Changing files always reads them


class Pic:
    """A picture on disk. Only its facts are kept, so a big library does not fill the memory."""
    __slots__ = ("path", "index", "type", "sha", "side", "plain")

    def __init__(self, path, index, typ, data):
        self.path, self.index, self.type, self.sha = path, index, typ, sha(data)
        info = inspect(data)
        self.side, self.plain = info or (0, False)

    @classmethod
    def known(cls, path, index, facts):
        p = cls.__new__(cls)
        p.path, p.index, (p.type, p.sha, p.side, p.plain) = path, index, facts
        return p

    @classmethod
    def file(cls, path):
        """A picture that is a file of its own."""
        read = lambda: cls(path, None, 3, path.read_bytes()).facts()
        return cls.known(path, None, FACTS.of(path, read) if FACTS is not None else read())

    def facts(self):
        return [self.type, self.sha, self.side, self.plain]

    def data(self):
        return self.path.read_bytes() if self.index is None else Track(self.path).pics()[self.index][1]


def shrink(data, size):
    im = ImageOps.exif_transpose(Image.open(io.BytesIO(data)))
    if im.mode in ("RGBA", "LA", "P"):
        im = im.convert("RGBA")
        im = Image.alpha_composite(Image.new("RGBA", im.size, "white"), im)
    im = im.convert("RGB")
    im.thumbnail((size, size), Image.LANCZOS)  # never enlarges
    out = io.BytesIO()
    im.save(out, "JPEG", quality=90, optimize=True, progressive=False)
    return out.getvalue()


def fingerprint(data):
    im = Image.open(io.BytesIO(data))
    return im.width / im.height, list(im.convert("L").resize((16, 16), Image.BOX).tobytes())


def same_picture(a, b):
    (ra, a), (rb, b) = fingerprint(a), fingerprint(b)
    return abs(ra - rb) < 0.03 and sum(abs(x - y) for x, y in zip(a, b)) / 256 < 6


# ---------- finding covers online ----------
# Words that do not make it a different cover. Anything else in brackets has to match.
NEUTRAL = set("""remaster remastered remasters deluxe expanded edition version anniversary bonus track tracks explicit clean special
collectors collector limited digital original recording album ep the a an and of by with disc cd reissue super mono stereo hi res hd master mastered""".split())
ROMAN = {"ii": 2, "iii": 3, "iv": 4, "v": 5, "vi": 6, "vii": 7, "viii": 8, "ix": 9, "x": 10, "xi": 11, "xii": 12, "xiii": 13}
WORDS = {w: i for i, w in enumerate("zero one two three four five six seven eight nine ten".split())}


def words(s):
    s = unicodedata.normalize("NFKD", s.replace("Æ", "Ae").replace("æ", "ae"))
    s = "".join(c for c in s if not unicodedata.combining(c)).casefold().replace("&", " and ").replace("'", "").replace("’", "")
    return re.findall(r"[^\W_]+", s)


def title_parts(s):
    """(words of the name, numbers in it, words in brackets that make it a different release)"""
    extra = " ".join(re.findall(r"[\(\[](.*?)[\)\]]", s))
    core = re.sub(r"[\(\[].*?[\)\]]", " ", s)
    tail = re.search(r"\s[-–:]\s*((?:\d+\w* )?(?:remaster|deluxe|expanded|single|ep\b|live).*)$", core, re.I)
    if tail:
        extra, core = extra + " " + tail[1], core[:tail.start()]
    w = [x for x in words(core) if x not in ("the", "a", "an", "and")]
    numbers, names = [], []
    for i, x in enumerate(w):
        if x.isdigit():
            numbers.append(int(x))
        elif x in ROMAN and (i or len(w) == 1):
            numbers.append(ROMAN[x])
        elif x == "i" and i and i == len(w) - 1:
            numbers.append(1)
        elif x in WORDS and i and w[i - 1] in ("part", "pt", "vol", "volume", "chapter", "disc", "book"):
            numbers.append(WORDS[x])
        elif x not in ("vol", "volume", "part", "pt"):
            names.append(x)
    other = {x for x in words(extra) if x not in NEUTRAL and not re.fullmatch(r"\d+(?:st|nd|rd|th)|(?:19|20)\d\d", x)}
    return names, numbers, other


def close(a, b):
    """The same words, allowing one small spelling difference."""
    if len(a) != len(b) or not a:
        return a == b
    odd = [(x, y) for x, y in zip(a, b) if x != y]
    return not odd or (len(odd) == 1 and min(map(len, odd[0])) > 4 and difflib.SequenceMatcher(None, *odd[0]).ratio() > 0.8)


def same_album(want, got):
    a, b = title_parts(want), title_parts(got)
    return bool(a[0] or a[1]) and close(a[0], b[0]) and a[1] == b[1] and a[2] == b[2]


def same_artist(want, got):
    strip = lambda s: [x for x in words(s) if x not in ("the", "and")]
    a = strip(want)
    return bool(a) and any(close(a, strip(g)) for g in [got, *re.split(r"[,/;]", got)])


def fetch(url):
    req = urllib.request.Request(url, headers={"User-Agent": "daptimizer/1.0"})
    with urllib.request.urlopen(req, timeout=15) as r:
        return r.read(20_000_000)


SEARCHES = None
BUSY = {}  # until when not to ask a site that has had too many questions


SITES = {"Apple Music": "https://itunes.apple.com/search?entity=album&limit=25&term=", "Deezer": "https://api.deezer.com/search/album?limit=25&q="}


def results(site, data):
    """(artist, album, picture, small picture, is it a single) for each album in a site's answer."""
    for r in data.get("results", data.get("data", [])):
        if site == "Deezer":
            a, t, pic, small = r["artist"]["name"], r["title"], r.get("cover_xl"), r.get("cover_medium")
            single = r.get("record_type") == "single"
        else:
            a, t, pic = r.get("artistName", ""), r.get("collectionName", ""), r.get("artworkUrl100", "")
            small, pic = pic.replace("100x100bb", "300x300bb"), pic.replace("100x100bb", "1200x1200bb")
            single = t.lower().endswith("- single")
            t = re.sub(r"\s+-\s+(?:Single|EP)$", "", t)
        if pic:
            yield a, t, pic, small or pic, single


def search_cover(artist, album, songs=9):
    """[url, small url, description] from Apple Music or Deezer, only when it is surely the same album. False if a site couldn't be asked, so there may be one."""
    global SEARCHES
    if not words(artist) or not words(album) or words(album)[0] in ("unknown", "untitled"):
        return None
    store = CACHE / "searches.json"
    if SEARCHES is None:
        try:
            SEARCHES = json.loads(store.read_text(encoding="utf-8"))
        except Exception:
            SEARCHES = {}
    key = f"{artist}|{album}|{songs < 4}"
    old = SEARCHES.get(key)
    if old and time.time() - old[0] < (30 if old[1] else 3) * 86400:
        return old[1]
    q = urllib.parse.quote(re.sub(r"[\(\[].*?[\)\]]", "", f"{artist} {album}").strip())
    best, reached = None, 0
    for site, url in SITES.items():
        url += q
        if time.time() < BUSY.get(site, 0):
            continue
        try:
            data = json.loads(fetch(url))
            reached += 1
        except urllib.error.HTTPError as x:
            if x.code in (403, 429, 503):  # Apple allows about 20 searches a minute
                BUSY[site] = time.time() + 60
            continue
        except OSError:  # no answer. Waiting for one again at every album would take very long
            BUSY[site] = time.time() + 60
            continue
        except Exception:
            continue
        found = []
        for a, t, pic, small, single in results(site, data):
            if same_artist(artist, a) and same_album(album, t) and not (single and songs > 3):
                found.append((difflib.SequenceMatcher(None, t.casefold(), album.casefold()).ratio(), [pic, small, f"{a}, {t} ({site})"]))
        if found:
            best = max(found, key=lambda x: x[0])[1]
            break
    if best or reached == 2:  # do not remember a failed connection
        SEARCHES[key] = [time.time(), best]
        try:
            write_file(store, json.dumps(SEARCHES, ensure_ascii=False).encode())
        except OSError:
            pass
    return best or (None if reached == 2 else False)


# ---------- volume ----------
def measure(song):
    """Loudness of each 400 ms block (BS.1770), the peak, and whether the audio is damaged."""
    kind = song.path.suffix.lower()
    rate = "aresample=48000," if kind in (".dsf", ".dff") else ""  # leaves out DSD's ultrasonic noise
    r = subprocess.run([FFMPEG, "-hide_banner", "-nostats", "-loglevel", "error", "-i", str(song.path), "-map", "0:a:0", "-af",
                        rate + "ebur128=metadata=1:peak=sample,ametadata=mode=print:file=-", "-f", "null", "-"],
                       capture_output=True, text=True, errors="replace", stdin=subprocess.DEVNULL, **host.QUIET)
    if r.returncode:
        raise RuntimeError("the audio can't be read")
    blocks = array.array("f", (float(x) for x in re.findall(r"^lavfi\.r128\.M=(\S+)", r.stdout, re.M)))
    peaks = [float(x) for x in re.findall(r"^lavfi\.r128\.sample_peak=(\S+)", r.stdout, re.M)]
    damaged = (kind == ".flac" and bool(r.stderr.strip())) or (kind in (".flac", ".wav", ".aiff", ".aif", ".ape") and len(blocks) / 10 < song.length - 1)
    return array.array("f", (b for b in blocks[3:] if b > -70)), max(peaks, default=0.0), damaged


def gain(parts):
    power = [10 ** (b / 10) for p in parts for b in p]
    if not power:
        return "0.00 dB"
    gate = sum(power) / len(power) / 10
    kept = [p for p in power if p > gate]
    return f"{TARGET - 10 * math.log10(sum(kept) / len(kept)):.2f} dB"


# ---------- safe writing ----------
def audio_md5(path):
    r = subprocess.run([FFMPEG, "-v", "error", "-i", str(path), "-map", "0:a:0", "-c", "copy", "-f", "md5", "-"],
                       capture_output=True, text=True, errors="replace", stdin=subprocess.DEVNULL, **host.QUIET)
    if r.returncode or "MD5=" not in r.stdout:
        raise RuntimeError("the audio can't be read")
    return r.stdout.strip()


def edit(path, tags, pics, before=None, tidy=False, layout=None):
    """Change a copy, prove the music in it is identical, then swap it in."""
    path = Path(path)
    if reason := why_locked(path):
        raise RuntimeError(reason)
    before = before or audio_md5(path)
    tmp = path.with_name(f".daptmp-{uuid.uuid4().hex}{path.suffix}")
    try:
        host.duplicate(path, tmp)
        t = Track(tmp)
        for k, v in tags.items():
            t.set(k, v)
        if pics is not None:
            t.set_pics(pics)
        if tidy and t.untidy():
            t.tidy()
        if layout is not None:
            t.restore_layout(layout)
        t.save()
        if audio_md5(tmp) != before:
            raise RuntimeError("the audio check failed, so it was left as it was")
        host.replace(tmp, path)
    except Exception as x:
        if disk_full(x):
            raise Halt(FULL_DISK) from x
        raise
    finally:
        host.discard(tmp)


def write_file(path, data):
    path = Path(path)
    if path.exists() and (reason := why_locked(path)):
        raise RuntimeError(f"{path.name}: {reason}")
    path.parent.mkdir(parents=True, exist_ok=True)
    tmp = path.with_name(f".daptmp-{uuid.uuid4().hex}")
    try:
        tmp.write_bytes(data)
        host.replace(tmp, path)
    except OSError as x:
        if disk_full(x):
            raise Halt(FULL_DISK) from x
        raise
    finally:
        host.discard(tmp)


# ---------- undo ----------
class Journal:
    """Writes down how things were before each change, so a run can be undone even after a crash."""
    def __init__(self, library):
        self.dir, self.library = STATE / "undo" / datetime.datetime.now().strftime("%Y-%m-%d %H.%M.%S"), str(library)
        self.f, self.lock = None, threading.Lock()

    def keep(self, data):
        p = self.dir / sha(data)
        with self.lock:
            if not p.exists():
                write_file(p, data)
        return p.name

    def log(self, **entry):
        with self.lock:
            try:
                if not self.f:
                    self.dir.mkdir(parents=True, exist_ok=True)
                    self.f = open(self.dir / "journal.jsonl", "a", encoding="utf-8")
                    self.f.write(json.dumps({"do": "run", "library": self.library}) + "\n")
                self.f.write(json.dumps(entry, ensure_ascii=False) + "\n")
                self.f.flush()
                os.fsync(self.f.fileno())
            except OSError as x:
                raise Halt(FULL_DISK if disk_full(x) else f"Can't write the undo record: {x}") from x


def read_journal(run):
    """(library, entries). A line cut short by a crash is skipped."""
    library, out = None, []
    with open(run / "journal.jsonl", encoding="utf-8", errors="replace") as f:
        for line in f:
            try:
                e = json.loads(line)
                if e["do"] == "run":
                    library = e["library"]
                elif e["path"]:
                    out.append(e)
            except (ValueError, KeyError, TypeError):
                pass
    return library, out


def runs_for(library):
    """Runs that can be undone for this library, oldest first."""
    out = []
    for p in sorted((STATE / "undo").glob("*")):
        if (p / "journal.jsonl").exists():
            lib, entries = read_journal(p)
            if entries and (lib == str(library) if lib else Path(entries[0]["path"]).is_relative_to(library)):
                out.append((p, entries))
    return out


def hidden_names(library):
    """Full artist names from earlier runs, for songs changed before the name was kept in the file."""
    out = {}
    for _, entries in runs_for(library):
        for e in entries:
            if e.get("renamed"):  # the person chose a new artist, so the old name must not come back
                out.pop(e["path"], None)
            elif e["do"] == "track" and e["tags"].get("artist"):
                out[e["path"]] = e["tags"]["artist"]
    return out


class Finder:
    """Finds songs that were moved or renamed since a run, by their audio."""
    def __init__(self, library):
        self.library, self.index, self.folders = library, None, {}

    def find(self, entry):
        old = Path(entry["path"])
        if old.exists():
            return old
        if old.parent in self.folders and (p := self.folders[old.parent] / old.name).exists() and not entry.get("id"):
            return p
        if self.index is None:
            self.index = []
            for d, _, files in walk(self.library):
                self.index += [d / f for f in files if Path(f).suffix.lower() in KINDS]
        kind = [p for p in self.index if p.suffix.lower() == old.suffix.lower() and p.exists()]
        named = [p for p in kind if p.name == old.name]
        if entry.get("id"):
            for p in named + [p for p in kind if p.name != old.name and self.length(p) == entry.get("length")]:
                try:
                    if audio_md5(p) == entry["id"]:
                        break
                except RuntimeError:
                    pass
            else:
                return None
        elif len(named) == 1:  # a record from before the audio was noted
            p = named[0]
        else:
            return None
        self.folders[old.parent] = p.parent
        return p

    @staticmethod
    def length(p):
        try:
            return round(Track(p).length, 2)
        except Exception:
            return None

    def place(self, path):
        """Where a cover or artwork file would be now."""
        for old, new in self.folders.items():
            if path.is_relative_to(old):
                return new / path.relative_to(old)
        return path


def changed_since(path, e):
    """(tags to put back, pictures to put back or None, what somebody changed after the run and keeps)"""
    if "new" not in e:  # a record from before the new values were noted
        return e["tags"], e["pics"], []
    t, text, tags, kept = Track(path), "/".join, {}, []  # ID3v2.3 joins several values with a slash
    for k, old in e["tags"].items():
        now = text(t.get(k))
        if now == text(e["new"]["tags"][k]):
            tags[k] = old
        elif now != text(old):
            kept.append("volume" if k in RG else "album artist" if k in ("albumartist", "album artist") else "album name" if k == "album"
                        else "song numbers" if k in NUMBERS else "title" if k == "title" else "genre" if k == "genre" else "year" if k in YEARS else "artist")
    pics = e["pics"]
    if pics is not None:
        now = sorted(sha(d) for _, d in t.pics())
        if now != sorted(e["new"]["pics"]):
            if now != sorted(h for _, h in pics):
                kept.append("cover")
            pics = None
    return tags, pics, list(dict.fromkeys(kept))


def undo(library):
    only_one()
    runs = runs_for(library)
    if not runs:
        raise Halt("There is nothing to undo.")
    run, entries = runs[-1]
    finder, done, failed, left, kept = Finder(library), 0, [], [], []
    order = entries[::-1]
    order = [e for e in order if e["do"] == "track"] + [e for e in order if e["do"] != "track"]  # songs first, to learn moved folders
    for n, e in enumerate(order, 1):
        if STOP.is_set():
            left = order[n - 1:]
            break
        progress(f"Putting back file {n} of {len(order)}", n, len(order))
        try:
            if e["do"] == "track":
                p = finder.find(e)
                if not p:
                    raise RuntimeError("this song isn't in the library any more")
                tags, pics, later = changed_since(p, e)
                if tags or pics is not None or e.get("layout"):
                    edit(p, tags, None if pics is None else [(t, (run / h).read_bytes()) for t, h in pics], layout=e.get("layout"))
                if later:
                    kept.append(f"{short(p, library)}: you changed the {' and '.join(later)} after this run, so that was kept")
            else:
                p = finder.place(Path(e["path"]))
                now = sha(p.read_bytes()) if p.exists() else None
                if now and now not in (e["new"], e["old"]):
                    kept.append(f"{short(p, library)}: you changed this picture after this run, so it was kept")
                    continue
                if e["old"]:
                    if now != e["old"]:
                        write_file(p, (run / e["old"]).read_bytes())
                elif p.exists() and sha(p.read_bytes()) == e["new"]:
                    p.unlink()
                    if e.get("made_dir") and not any(x for x in p.parent.iterdir() if x.name not in host.LITTER):
                        shutil.rmtree(p.parent)
            done += 1
        except Halt:
            raise
        except Exception as x:
            failed.append((e, f"{short(e['path'], library)}: {x}"))
    progress("")
    if left:  # stopped early: keep the rest for next time
        lines = [{"do": "run", "library": str(library)}, *left[::-1]]
        write_file(run / "journal.jsonl", "".join(json.dumps(x, ensure_ascii=False) + "\n" for x in lines).encode())
    elif failed:  # keep the data, but let the next undo reach the run before this one
        write_file(run / "failed.jsonl", "".join(json.dumps(e, ensure_ascii=False) + "\n" for e, _ in failed).encode())
        (run / "journal.jsonl").rename(run / "undone.jsonl")
    else:
        shutil.rmtree(run)
    problems = [text for _, text in failed] + kept
    if JSON:
        emit(type="undone", done=done, problems=problems, stopped=bool(left))
    else:
        print(f"Put back {done} files from the run on {run.name}.", *problems, sep="\n   ! " if problems else "")


# ---------- working out what an album needs ----------
class Song:
    """The facts about one file."""
    KEEP = ("album", "by", "length", "artist", "full", "have", "disc", "track", "untidy")

    def __init__(self, path):
        self.path = Path(path)
        facts, pics = FACTS.of(self.path, self.read) if FACTS is not None else self.read()
        for k, v in zip(self.KEEP, facts):
            setattr(self, k, v)
        self.pics = [Pic.known(self.path, i, p) for i, p in enumerate(pics)]
        readable = [p for p in self.pics if p.side]
        self.front = next((p for p in readable if p.type == 3), readable[0] if readable else None)

    def read(self):
        t = Track(self.path)
        first = lambda k: next((v.strip() for v in t.get(k) if v.strip()), "")
        disc, track = (int(m[0]) if (m := re.match(r"\d+", first(k))) else 0 for k in ("discnumber", "tracknumber"))
        return [[first("album"), first("albumartist"), t.length, t.get("artist"), t.get(FULL), {k: t.get(k)[0] for k in RG if t.get(k)}, disc, track, t.untidy()],
                [Pic(self.path, i, typ, d).facts() for i, (typ, d) in enumerate(t.pics())]]


class Album:
    """The songs of one album in one folder. `alone` means nothing else shares the folder."""
    def __init__(self, path, songs, alone, opt):
        self.path, self.songs, self.alone, self.opt, self.warnings = path, songs, alone, opt, []
        self.title = songs[0].album if songs else ""
        self.by = next((s.by for s in songs if s.by), "")
        self.artist = self.by or next(iter(main_artist(songs[0].artist)), "") if songs else ""
        self.key = json.dumps([str(path), self.title.casefold(), self.by.casefold()], ensure_ascii=False)
        self.loose = self.images(path) if alone else []
        self.above = self.images(path.parent) if alone and not self.loose and DISC.match(path.name) else []  # a set's shared cover
        self.saved, self.sources = [], {}
        for p in sorted((path / "Artwork").glob("Original *")):
            try:
                self.saved.append(Pic.file(p))
            except OSError:
                pass
        self.saved = [p for p in self.saved if p.side]
        self.plan()

    def images(self, folder):
        out = []
        for n in sorted(os.listdir(folder)):
            p = folder / n
            if n[0] != "." and p.stem.lower() in COVER_NAMES and p.suffix.lower() in COVER_EXTS and p.is_file() and not p.is_symlink():
                pic = Pic.file(p)
                if pic.side:
                    out.append(pic)
                else:
                    self.warnings.append(f"{n} is not a readable picture.")
        return sorted(out, key=lambda x: (COVER_EXTS.index(x.path.suffix.lower()) // 2, COVER_NAMES.index(x.path.stem.lower())))

    def larger(self, pic):
        """The saved original of this picture, if it would give this player a sharper one."""
        if pic.sha not in self.sources:
            fits = [s for s in self.saved if pic.side < self.opt.size and min(self.opt.size, s.side) > pic.side + 2]
            fits = [s for s in fits if same_picture(s.data(), pic.data())] if fits else []
            self.sources[pic.sha] = max(fits, key=lambda s: s.side, default=None)
        return self.sources[pic.sha]

    def ready(self, pic):
        return pic.plain and pic.side <= self.opt.size and not self.larger(pic)

    def plan(self):
        o = self.opt
        self.untidy = [s.path for s in self.songs if s.untidy] if o.tidy else []
        self.artists, self.need_rg, self.fix_art, self.no_art, self.fix_loose = {}, [], [], [], []
        self.cover, self.online, self.unsure = None, None, False
        for s in self.songs:
            if o.feat == "off":
                new = main_artist(s.artist, s.by)
            else:  # bring back guests hidden earlier, unless the artist was edited since
                new = s.full or o.hidden.get(str(s.path), [])
                if main_artist(new, s.by) != s.artist:
                    new = s.artist
            if new and s.artist != new and not o.no_artist:
                self.artists[s.path] = (s.artist, new)
            if not o.no_volume and (o.relevel or any(k not in s.have for k in (RG if s.album else RG[:2]))):
                self.need_rg.append(s.path)
        if o.no_covers:
            return
        for s in self.songs:
            if not s.front:
                self.no_art.append(s.path)
            elif not all(self.ready(p) for p in s.pics if p.side):
                self.fix_art.append(s.path)
        self.fix_loose = [p for p in self.loose if not self.ready(p) and (p.path.suffix.lower() in (".jpg", ".jpeg") or not p.path.with_suffix(".jpg").exists())]
        fronts = {s.front.sha: s.front for s in self.songs if s.front}
        common = collections.Counter(s.front.sha for s in self.songs if s.front).most_common(1)
        self.cover = self.loose[0] if self.loose else fronts[common[0][0]] if common else self.above[0] if self.above else None
        if not self.cover and self.songs and not o.offline:
            found = search_cover(self.artist, self.title, len(self.songs))
            self.online, self.unsure = found or None, found is False

    @property
    def add_folder_image(self):
        return self.alone and not self.loose and not self.opt.no_covers and bool(self.cover or self.online)

    @property
    def missing(self):
        return bool(self.no_art) and not self.cover and not self.online

    @property
    def work(self):
        return bool(self.artists or self.untidy or self.need_rg or self.fix_art or self.fix_loose or self.add_folder_image or (self.no_art and not self.missing))

    def renames(self):
        return collections.Counter((", ".join(a), ", ".join(b)) for a, b in self.artists.values())


def short(path, library):
    p = Path(path)
    return str(p.relative_to(library)) if p.is_relative_to(library) else str(p)


def plain_name(name):
    """Whether a name is proper text. On Linux it can be any bytes, and those can't be passed on to the app."""
    try:
        return bool(name.encode())
    except UnicodeEncodeError:
        return False


def walk(root, odd=None):
    """Like os.walk, but stays on this drive and out of apps, hidden folders and folders starting with "_". `odd` collects what has a name that isn't text."""
    device = os.stat(root).st_dev
    for d, ds, fs in os.walk(root):
        d = Path(d)
        if odd is not None:
            odd += [d / x for x in ds + fs if not plain_name(x)]
        ds[:] = sorted(x for x in ds if x[0] not in "._" and plain_name(x) and not host.skip_folder(x) and not x.endswith((".app", ".musiclibrary", ".photoslibrary", ".logicx", ".band"))
                       and host.same_drive(d / x, device))
        yield d, ds, sorted(f for f in fs if f[0] != "." and plain_name(f) and not (d / f).is_symlink())


def group(songs):
    """Split a folder's songs by album, so loose songs are not treated as one album."""
    out = collections.defaultdict(list)
    for s in songs:
        out[s.album.casefold()].append(s)
    for name, same in list(out.items()):
        by = {s.by.casefold() for s in same if s.by}
        if len(by) > 1 and name:  # two albums with the same name
            del out[name]
            for s in same:
                out[name, s.by.casefold()].append(s)
    return list(out.values())


def read_folder(d, files, opt, skipped):
    songs = []
    for f in files:
        try:
            if host.in_cloud(os.stat(d / f)):
                skipped.append((d / f, f"Still in {host.CLOUD}, not downloaded to this {host.COMPUTER}"))
                continue
            songs.append(Song(d / f))
        except Exception:
            skipped.append((d / f, "Can't be read. It may be damaged"))
    parts = group(songs)
    named = sum(bool(p[0].album) for p in parts)  # songs with no album tag don't stop the only album from owning the folder
    return [Album(d, p, len(parts) == 1 or (named == 1 and bool(p[0].album)), opt) for p in parts]


def scan(library, opt):
    todo, skipped, albums, odd = [], [], [], []
    for d, ds, fs in walk(library, odd):
        if any(f.lower().endswith(UNFINISHED) for f in fs):
            skipped.append((d, "Download not finished"))
            continue
        music = [f for f in fs if Path(f).suffix.lower() in KINDS]
        other = collections.Counter(Path(f).suffix.lower()[1:].upper() for f in fs if Path(f).suffix.lower() in UNSUPPORTED)
        for kind, n in other.items():
            skipped.append((d, f"{n} {kind} file{'s' * (n > 1)}, a type this app can't update"))
        if music:
            todo.append((d, music))
    for x in odd:
        if x.is_dir() or x.suffix.lower() in KINDS:
            skipped.append((Path(os.fsencode(x).decode("utf-8", "replace")), "Its name has characters this app can't read. Rename it to include it"))
    for x in sorted(library.glob("_*")):
        if plain_name(x.name) and x.is_dir() and any(f.suffix.lower() in KINDS for f in x.rglob("*")):
            skipped.append((x, 'Folders starting with "_" are left alone'))
    for i, (d, music) in enumerate(todo, 1):
        progress(f"Looking at folder {i} of {len(todo)}", i, len(todo))
        albums += read_folder(d, music, opt, skipped)
        if STOP.is_set():
            break
    progress("")
    share_volume(albums)
    return albums, skipped


def number_in(text):
    m = re.match(r"\s*([-+]?\d+(?:\.\d+)?)", text or "")
    return float(m[1]) if m else None


def share_volume(albums):
    """An album has one album volume. When a song or a disc was added, or the songs in a folder disagree, it's measured again for all of them."""
    for discs in sets(albums):
        if discs[0].opt.no_volume or not discs[0].title:
            continue
        missing = any(k not in s.have for a in discs for s in a.songs for k in RG[2:])
        def differ(a):
            v = [number_in(s.have.get(RG[2])) for s in a.songs]
            return None in v or max(v) - min(v) > .1
        if missing or any(differ(a) for a in discs):
            for a in discs:
                a.need_rg = [s.path for s in a.songs]


def sets(albums):
    """Join the discs of one album: folders named CD 1 and CD 2, or folders whose songs have the same album and album artist and never the same number."""
    out = collections.defaultdict(list)
    for a in albums:
        disc = a.alone and DISC.match(a.path.name)
        out[(a.path.parent, a.title.casefold(), "set") if disc else (a.path, a.key)].append(a)
    same = collections.defaultdict(list)
    for g in out.values():
        same[(g[0].title.casefold(), g[0].by.casefold()) if g[0].title and g[0].by else id(g)].append(g)
    joined = []
    for gs in same.values():
        numbers = [(s.disc, s.track) for g in gs for a in g for s in a.songs]
        if len(gs) > 1 and all(t for _, t in numbers) and len(set(numbers)) == len(numbers):
            joined.append(sorted((a for g in gs for a in g), key=lambda a: min((s.disc, s.track) for s in a.songs)))
        else:
            joined += gs
    return joined


def disc_in(title):
    """("Skull & Bones", 2) for "Skull & Bones (2)" or "Skull & Bones [Disc 2]", and (title, 0) for any other."""
    m = DISC_IN_TITLE.match(title) or NUMBER_IN_TITLE.match(title)
    return (m[1], int(m[2]) if m[2].isdigit() else WORDS[m[2].lower()]) if m else (title, 0)


def disc_count(g):
    """How many discs a player would show for these folders."""
    numbers = [(s.disc or 1, s.track) for a in g for s in a.songs]
    n = len({d for d, _ in numbers})
    return n if n > 1 or len(set(numbers)) == len(numbers) else len(g)


def separate_discs(groups):
    """Discs that are separate albums only because their titles or folders say which disc they are: {id of a disc: (title, [ids in order])}."""
    found = collections.defaultdict(list)
    for g in groups:
        title, n = disc_in(g[0].title)
        if not n and len(g) == 1 and (m := re.search(r"\b(?:cd|disc|disk)\s*(\d{1,2})\b", g[0].path.name, re.I)):
            n = int(m[1])
        if n and g[0].artist:
            found[title.casefold(), g[0].artist.casefold()].append((n, title, g[0].key))
    out = {}
    for discs in found.values():
        discs.sort()
        if len(discs) > 1 and [n for n, *_ in discs] == list(range(1, len(discs) + 1)):
            for _, _, key in discs:
                out[key] = discs[0][1], [k for *_, k in discs]
    return out


def emit(**event):
    print(json.dumps(event, ensure_ascii=False), flush=True)


def fault(x):
    """What kind of error it was and where in the code, for a bug report. Reports are public, so its message stays out: it can hold a song's name or a path."""
    def kind(x):
        number = getattr(x, "errno", None)
        return type(x).__name__ + (f" {errno.errorcode.get(number, number)}" if isinstance(number, int) else "")

    before, lines, at = x.__cause__ or x.__context__, [], x.__traceback__
    while at:
        code = at.tb_frame.f_code
        lines.append("%s:%d %s" % (re.split(r"[\\/]", code.co_filename)[-1], at.tb_lineno, code.co_name))
        at = at.tb_next
    return "\n".join([kind(x) + (f" after {kind(before)}" if before else ""), *lines[-10:]])


def progress(text, n=0, total=0):
    if JSON:
        if text:
            emit(type="progress", text=text, n=n, total=total)
    elif sys.stdout.isatty():
        print("\r\033[K" + text, end="", flush=True)


# ---------- making the changes ----------
def only_one():
    """Stop two runs from changing the library at the same time."""
    global LOCK
    STATE.mkdir(parents=True, exist_ok=True)
    LOCK = host.lock(STATE / "lock")
    if not LOCK:
        raise Halt("DAPtimizer is still working on your library or copying to a player. Try again when it has finished.")


def level(discs, problems, step, library):
    """ReplayGain tags for one album. All its discs share one album volume."""
    songs = [s for a in discs for s in a.songs]
    need = {p for a in discs for p in a.need_rg}
    got = {}
    with cf.ThreadPoolExecutor(min(10, os.cpu_count() or 4)) as pool:
        jobs = {pool.submit(measure, s): s for s in songs}
        for j in cf.as_completed(jobs):
            step()
            s = jobs[j]
            try:
                blocks, peak, damaged = j.result()
                got[s.path] = blocks, peak
                if damaged:
                    problems.append(f"{short(s.path, library)}: the audio is damaged or cut short, so download this song again")
            except Exception as x:
                problems.append(f"{short(s.path, library)}: {x}")
            if STOP.is_set():
                pool.shutdown(wait=True, cancel_futures=True)
                return {}
    whole = len(got) == len(songs)
    relevel = discs[0].opt.relevel
    def stale(s, k, new):
        """Whether the album volume in this song isn't the one just measured. Opus has no place for peaks."""
        now = s.have.get(k)
        return now is None or now != "n/a" and (number_in(now) is None or abs(number_in(now) - number_in(new)) > .005)
    album = {RG[2]: gain([b for b, _ in got.values()]), RG[3]: f"{max(p for _, p in got.values()):.6f}"} if whole else {}
    tags = {}
    for s in songs:
        if s.path in need and s.path in got:
            new = {k: v for k, v in ((RG[0], gain([got[s.path][0]])), (RG[1], f"{got[s.path][1]:.6f}")) if relevel or k not in s.have}
            new |= {k: v for k, v in album.items() if s.album and (relevel or stale(s, k, v))}
            tags[s.path] = {k: [v] for k, v in new.items()}
    return tags


def prepare_pictures(a, j, problems, library):
    """Store the originals and update the folder's images. Returns the new pictures for each song."""
    small, opt = {}, a.opt

    def save(path, data):
        new_dir = not path.parent.exists()
        old = path.read_bytes() if path.exists() else None
        if old is not None and (reason := why_locked(path)):
            raise RuntimeError(f"{path.name}: {reason}")
        j.log(do="file", path=str(path), old=j.keep(old) if old is not None else None, new=sha(data), made_dir=new_dir)
        write_file(path, data)

    def ready(pic, data=None, kind="cover"):
        if pic.sha not in small:
            data = data or pic.data()
            source = a.larger(pic)
            small[pic.sha] = data if a.ready(pic) else shrink(source.data() if source else data, opt.size)
            if pic.side > opt.size and not any(s.side >= pic.side and same_picture(s.data(), data) for s in a.saved):
                dest = a.path / "Artwork" / f"Original {kind} {pic.sha[:6]}{ {'image/png': '.png', 'image/webp': '.webp'}.get(mime(data), '.jpg') }"
                if not dest.exists():
                    save(dest, data)
                a.saved.append(Pic(dest, None, 3, data))
        return small[pic.sha]

    cover, found = a.cover, None
    if a.online:
        try:
            found = fetch(a.online[0])
            cover = Pic(a.path / "online", None, 3, found)
            if not cover.side:
                raise RuntimeError("it was not a picture")
        except Exception as x:
            problems.append(f"{short(a.path, library)}: couldn't download the cover ({x})")
            cover = found = None
    pics = {}
    for s in a.songs:
        if s.path in a.fix_art or (s.path in a.no_art and cover):
            embedded = Track(s.path).pics()
            new = [] if s.front else [(3, ready(cover, found))]
            for p in s.pics:
                if p is s.front:
                    new.insert(0, (3, ready(p, embedded[p.index][1])))
                elif p.side:
                    new.append((p.type if p.type != 3 else 0, ready(p, embedded[p.index][1], "picture")))
            pics[s.path] = new
    for p in a.fix_loose:
        if p.path.suffix.lower() in (".jpg", ".jpeg"):
            save(p.path, ready(p))
        else:  # keep the PNG or WebP and put a JPEG beside it, which players read first
            save(p.path.with_suffix(".jpg"), ready(p))
    if a.add_folder_image and cover:
        save(a.path / "folder.jpg", ready(cover, found))
    return pics, bool(found)


def apply(albums, opt, library):
    only_one()
    j, problems, count, covers = Journal(library), [], collections.Counter(), 0
    share_volume(albums)
    albums = [a for a in albums if a.work]
    total = sum(len(a.songs) for a in albums) * 2 or 1
    halted = None

    def update(s, a, tags, pics):
        if STOP.is_set():
            return
        try:
            if not tags and pics is None and s.path not in a.untidy:
                return
            if reason := why_locked(s.path):
                raise RuntimeError(reason)
            t = Track(s.path)
            before = audio_md5(s.path)
            old = [(ty, j.keep(d)) for ty, d in t.pics()] if pics is not None else None
            j.log(do="track", path=str(s.path), tags={k: t.get(k) for k in tags}, pics=old, id=before, length=round(t.length, 2),
                  new={"tags": tags, "pics": None if pics is None else [sha(d) for _, d in pics]},
                  **({"layout": t.layout()} if opt.tidy else {}))
            edit(s.path, tags, pics, before, tidy=opt.tidy)
            count["songs"] += 1
        except Halt:
            STOP.set()
            raise
        except Exception as x:
            if disk_full(x):
                STOP.set()
                raise Halt(FULL_DISK) from x
            problems.append(f"{short(s.path, library)}: {x}")

    try:
        for discs in sets(albums):
            if STOP.is_set():
                break
            name = discs[0].title or discs[0].path.name
            for a in discs:
                for old in a.path.glob(".daptmp-*"):  # left by a crash
                    old.unlink(missing_ok=True)

            def step(text):
                count["steps"] += 1
                progress(text, min(count["steps"], total), total)

            if any(a.need_rg for a in discs):
                rg = level(discs, problems, lambda: step(f"Measuring {name}"), library)
            else:
                rg = {}
                count["steps"] += sum(len(a.songs) for a in discs)
            for a in discs:
                if STOP.is_set():
                    break
                progress(f"Updating {name}", min(count["steps"], total), total)
                pics = {}
                if not opt.no_covers:
                    try:
                        pics, new = prepare_pictures(a, j, problems, library)
                        covers += new
                    except Halt:
                        raise
                    except Exception as x:
                        problems.append(f"{short(a.path, library)}: cover not changed ({x})")
                jobs = []
                with cf.ThreadPoolExecutor(3) as pool:
                    for s in a.songs:
                        tags = dict(rg.get(s.path, {}))
                        if s.path in a.artists:
                            old, tags["artist"] = a.artists[s.path]
                            tags[FULL] = old if opt.feat == "off" else []
                        jobs.append(pool.submit(update, s, a, tags, pics.get(s.path)))
                    for x in cf.as_completed(jobs):
                        step(f"Updating {name}")
                for x in jobs:
                    x.result()
    except Halt as x:
        halted = str(x)
        problems.insert(0, halted)
    except OSError as x:
        if not disk_full(x):
            raise
        halted = FULL_DISK
        problems.insert(0, halted)
    progress("")
    return count["songs"], covers, problems, bool(halted) or STOP.is_set()


# ---------- keeping away from players ----------
def own_drives(add=None):
    """The drives that held a library before there was any player's folder on them."""
    store = STATE / "library drives.json"
    try:
        known = json.loads(store.read_text(encoding="utf-8"))
    except (OSError, ValueError):
        known = []
    if add and add not in known:
        known.append(add)
        write_file(store, json.dumps(known).encode())
    return known


def check_library(path):
    """The library as a full path, or a Halt that says why it can't be used."""
    p = Path(path).expanduser()
    if not p.is_dir():
        raise Halt(f"Can't find the music folder {p}. If it's on an external drive, connect the drive.")
    p = host.full(p)
    if host.too_broad(p):
        raise Halt("That folder holds more than music. Choose your music folder itself.")
    top = p
    while not os.path.ismount(top):
        top = top.parent
    if host.may_be_player(top):
        try:
            marks = PLAYER_FILES & set(os.listdir(top))
        except OSError:
            marks = set()
        disk = host.drive(top)
        if marks <= {"_explaylist_data"} and disk and not disk["card"]:  # playlists for the Q2 go in a folder with this name in the library too
            if marks and (disk["fs"] not in ("exfat", "msdos") or disk["id"] in own_drives()):
                marks = set()
            elif not marks:
                own_drives(disk["id"])
        if marks or (disk and disk["card"]):
            raise Halt(f"That's a player or a memory card. Choose the music library on your {host.COMPUTER} or an external drive. "
                       "This app never changes files on a player.")
    if not host.can_write(p):
        raise Halt("That folder is read-only, so nothing in it can be changed.")
    return p


# ---------- talking to the app: one JSON object per line ----------
def thumb(pic):
    p = CACHE / (pic.sha + ".jpg")
    try:
        if p.exists():
            os.utime(p)  # still in use
        else:
            write_file(p, shrink(pic.data(), 480))
    except Exception:
        return str(p) if p.exists() else None
    return str(p)


def small_online(url):
    """A small copy of a cover found online, kept so it's fetched once."""
    p = CACHE / (sha(url.encode()) + ".jpg")
    try:
        if p.exists():
            os.utime(p)
        else:
            write_file(p, shrink(fetch(url), 300))
        return str(p)
    except Exception:
        return None


def drop_old_thumbs(days=90):
    """Small covers nothing has shown for a while. They're made again when they're needed."""
    for p in CACHE.glob("*.jpg"):
        try:
            if time.time() - p.stat().st_mtime > days * 86400:
                p.unlink()
        except OSError:
            pass


def app_scan(library, opt):
    global FACTS
    FACTS = Facts(library)
    albums, skipped = scan(library, opt)
    if not STOP.is_set() and FACTS.changed():
        FACTS.keep()
    FACTS = None
    songs = lambda n: f"{n} song{'s' * (n != 1)}"
    groups = sets(albums)
    apart = separate_discs(groups)
    for g in groups:
        changes, warnings = [], list(dict.fromkeys(w for a in g for w in a.warnings))
        fix, add = sum(len(a.fix_art) for a in g), sum(len(a.no_art) for a in g if a.cover)
        online = next((a.online for a in g if a.online), None)
        if online:
            changes.append(["cover", "Add this cover", online[2]])
        if add:
            changes.append(["cover", "Add the missing cover", songs(add)])
        if fix:
            changes.append(["cover", f"Fit the cover to {opt.size} px", songs(fix)])
        elif not online and any(a.fix_loose or a.add_folder_image for a in g):
            changes.append(["cover", "Update the album folder's cover", "Folder image"])
        if rg := sum(len(a.need_rg) for a in g):
            changes.append(["volume", "Level the volume", songs(rg)])
        if bad := sum(len(a.untidy) for a in g):
            changes.append(["tags", "Make the tags readable on this player", songs(bad)])
        for pair in dict.fromkeys(p for a in g for p in a.renames()):
            changes.append(["artist", *pair])
        if any(a.missing for a in g):
            warnings.append("Apple Music or Deezer couldn't be searched for a cover right now. Check again in a few minutes." if any(a.unsure for a in g if a.missing) else
                            "No cover found. Choose one yourself.")
        cover = next((a.cover for a in g if a.cover), None)
        base = g[0].path if len(g) == 1 else os.path.commonpath([a.path for a in g])
        joins = apart.get(g[0].key)
        emit(type="album", id=g[0].key, keys=[a.key for a in g], base=str(base), album=g[0].title or "Unknown Album",
             artist=g[0].artist or "Unknown Artist", tracks=sum(len(a.songs) for a in g), discs=disc_count(g),
             nocover=any(a.missing for a in g), apart={"title": joins[0], "ids": joins[1]} if joins else None,
             songs=[str(s.path) for a in g for s in a.songs], changes=changes, warnings=warnings, thumb=thumb(cover) if cover else small_online(online[1]) if online else None)
    runs = runs_for(library)
    drop_old_thumbs()
    last = {"date": runs[-1][0].name, "files": len(runs[-1][1]), "older": any(e["do"] == "track" and "new" not in e for e in runs[-1][1])} if runs else None
    emit(type="scanned", skipped=[[short(p, library), why] for p, why in skipped], undo=last)


def app_apply(library, listing, opt):
    keys, folders = set(json.loads(Path(listing).read_text(encoding="utf-8"))), []
    for k in keys:
        d = host.full(json.loads(k)[0])
        if not d.is_relative_to(library):
            raise Halt("That album is not in your music library.")
        if d not in folders:
            folders.append(d)
    skipped, albums = [], []
    for i, d in enumerate(sorted(folders), 1):
        progress("Getting started", i, len(folders) * 50)
        files = sorted(f for f in os.listdir(d) if f[0] != "." and Path(f).suffix.lower() in KINDS and not (d / f).is_symlink())
        albums += [a for a in read_folder(d, files, opt, skipped) if a.key in keys]
    changed, covers, problems, stopped = apply(albums, opt, library)
    problems += [f"{short(p, library)}: {why}" for p, why in skipped]
    emit(type="done", changed=changed, covers=covers, problems=problems, stopped=stopped)


words_in = lambda s: set(re.findall(r"\w+", s.casefold())) - {"the", "a", "and", "x", "with", "feat", "ft", "of", "y"}


def new_artist(t, name, feat):
    """The tags that move a song to another artist. Guests named after "feat." are kept. A song on a
    compilation by somebody else keeps its own artist, and only the album artist changes."""
    text = lambda k: next((v.strip() for v in t.get(k) if v.strip()), "")
    by, shown, full = text("albumartist") or text("album artist"), text("artist"), text(FULL)
    tags = {"albumartist": [name]}
    if t.get("album artist"):
        tags["album artist"] = [name]
    main = FEAT.sub("", shown).strip() or shown
    if not by or not main or by.casefold() == main.casefold() or words_in(by) & words_in(main):
        guests = next((m.group(0) for x in (full, shown) if (m := FEAT.search(x))), "")
        tags["artist"] = [name + guests if feat == "on" else name]
        tags[FULL] = [name + guests] if guests and feat == "off" else []
    return {k: v for k, v in tags.items() if t.get(k) != v}


def app_artist(library, listing, opt):
    """Gives songs a new artist: {"songs": [paths], "artist": name, "picks": [[old, new], ...]}."""
    req = json.loads(Path(listing).read_text(encoding="utf-8"))
    name, songs = " ".join(req["artist"].split()), own_songs(library, req["songs"])
    if not name:
        raise Halt("Type a name for the artist.")

    def change(t):
        return new_artist(t, name, opt.feat), None
    finish(library, change_songs(library, songs, change, opt, "Changing", renamed=True), req)


def change_songs(library, songs, change, opt, doing, j=None, **more):
    """Gives each song the tags and pictures that change(track) returns, with a way back. Returns (changed, problems)."""
    only_one() if j is None else None
    j, problems, changed = j or Journal(library), [], 0
    for n, p in enumerate(songs, 1):
        if STOP.is_set():
            break
        progress(f"{doing} song {n} of {len(songs)}", n, len(songs))
        try:
            if reason := why_locked(p):
                raise RuntimeError(reason)
            t = Track(p)
            tags, pics = change(t)
            if not tags and pics is None:
                continue
            before = audio_md5(p)
            old = None if pics is None else [(ty, j.keep(d)) for ty, d in t.pics()]
            j.log(do="track", path=str(p), tags={k: t.get(k) for k in tags}, pics=old, id=before, length=round(t.length, 2), **more,
                  new={"tags": tags, "pics": None if pics is None else [sha(d) for _, d in pics]}, **({"layout": t.layout()} if opt.tidy else {}))
            edit(p, tags, pics, before, tidy=opt.tidy)
            changed += 1
        except Halt as x:
            problems.insert(0, str(x))
            break
        except Exception as x:
            problems.append(f"{short(p, library)}: {x}")
    return changed, problems


def finish(library, result, req, covers=0):
    changed, problems = result
    if changed:  # albums ticked for a player stay ticked under the new name, and under the old one in case of an undo
        for f in (STATE / "cards").glob("*.json"):
            try:
                m = json.loads(f.read_text(encoding="utf-8"))
                picks = m["settings"]["picks"]
                add = [new for new in dict.fromkeys(new for old, new in req.get("picks", []) if old in picks) if new not in picks]
                if add:
                    m["settings"]["picks"] = picks + add
                    write_file(f, json.dumps(m, ensure_ascii=False).encode())
            except (OSError, ValueError, KeyError, TypeError):
                pass
    emit(type="done", changed=changed, covers=covers, problems=problems, stopped=STOP.is_set())


def own_songs(library, paths):
    songs = [host.full(p) for p in paths]
    if not songs or any(not p.is_relative_to(library) or p.suffix.lower() not in KINDS for p in songs):
        raise Halt("Those songs are not in your music library.")
    return songs


def app_combine(library, listing, opt):
    """Makes one album of several: {"discs": [[paths], ...] in order, "title", "artist", "one": number the songs straight through as one disc, "picks"}."""
    req = json.loads(Path(listing).read_text(encoding="utf-8"))
    title, artist = " ".join(req["title"].split()), " ".join(req["artist"].split())
    if not title or not artist:
        raise Halt("Type a name for the album and the artist.")
    numbers, disc, count, levels = {}, 0, 0, set()
    for paths in req["discs"]:
        songs = []
        for p in own_songs(library, paths):
            try:
                songs.append(Song(p))
            except Exception as x:  # a gap in the numbers would be worse than not starting
                raise Halt(f"{short(p, library)} can't be read, so nothing was changed.") from x
        levels |= {s.have.get(RG[2]) for s in songs}
        used = collections.Counter((s.disc, s.track) for s in songs)
        clash = {d for (d, _), n in used.items() if n > 1}  # the same numbers again in another folder: that folder is a disc of its own
        natural = lambda p: [int(x) if x.isdigit() else x for x in re.split(r"(\d+)", str(p).casefold())]
        which = lambda s: (s.disc, natural(s.path.parent) if s.disc in clash else [])
        songs.sort(key=lambda s: (*which(s), s.track or 9999, natural(s.path)))
        for _, part in itertools.groupby(songs, key=which):
            part, disc = list(part), disc + 1
            own = [s.track for s in part]
            good = all(own) and len(set(own)) == len(own)
            for n, s in enumerate(part, 1):
                count += 1
                numbers[s.path] = (1, count) if req.get("one", True) else (disc, s.track if good else n)

    def change(t):
        d, n = numbers[t.path]
        tags = {"album": [title], "albumartist": [artist], "discnumber": [str(d)], "tracknumber": [str(n)]}
        if t.get("album artist"):
            tags["album artist"] = [artist]
        tags |= {k: [] for k in ("disctotal", "totaldiscs", "tracktotal", "totaltracks") if t.get(k)}  # they'd be wrong now
        if len(levels) > 1:  # each disc had an album volume of its own, so it has to be measured for the whole album
            tags |= {k: [] for k in RG[2:] if t.get(k) not in ([], ["n/a"])}
        same = lambda k, v: [x.lstrip("0") for x in t.get(k)] == v if k in ("discnumber", "tracknumber") else t.get(k) == v
        return {k: v for k, v in tags.items() if not same(k, v)}, None
    finish(library, change_songs(library, list(numbers), change, opt, "Combining"), req)


EDITS = {"title": "Title", "artist": "Artist", "album": "Album", "albumartist": "Album artist", "track": "Track", "disc": "Disc", "year": "Year", "genre": "Genre"}


KEYS = {"track": ["tracknumber"], "disc": ["discnumber"], "year": YEARS, "albumartist": ["albumartist", "album artist"]}


def shown(t, what):
    """What a song says now, the way the app shows it."""
    return next((", ".join(v) for k in KEYS.get(what, [what]) if (v := [x.strip() for x in t.get(k) if x.strip()])), "")


def typed(what, text):
    """What somebody typed for a tag, tidied up. Raises Halt when a player couldn't use it."""
    text = " ".join(text.split())
    if what in ("title", "artist", "album") and not text:
        raise Halt(f"Type {'a title' if what == 'title' else f'a name for the {what}'}.")
    if what in ("track", "disc") and text and not re.fullmatch(r"[1-9]\d{0,2}", text := text.lstrip("0")):
        raise Halt(f"The {what} has to be a number from 1 to 999.")
    if what == "year" and text and not re.fullmatch(r"\d{4}(-(0[1-9]|1[0-2])-(0[1-9]|[12]\d|3[01]))?", text):
        raise Halt("Type the year as four digits, like 1999.")
    return text


def edited(t, want):
    """The tags that give a song the typed details. Only the ones that change are in it."""
    tags = {}
    for what, text in want.items():
        values = [text] if text else []
        if what in ("track", "disc"):
            key = "tracknumber" if what == "track" else "discnumber"
            now = next(iter(t.get(key)), "")
            if (re.match(r"0*(\d*)", now)[1] or "") == text:
                continue  # "05" is 5 already
            total = re.search(r"/\s*\d+", now)
            tags[key] = [text + total[0]] if text and total else values
        elif what == "year":  # a file can hold several dates, and any of them may be the one that's shown
            if shown(t, what) == text:
                continue
            tags |= {k: [text[:4]] if text else [] for k in YEARS if t.get(k)}
            tags["date"] = values
        elif what == "albumartist":
            tags["albumartist"] = values
            if t.get("album artist"):
                tags["album artist"] = values
        else:
            tags[what] = values
            if what == "artist" and t.get("artist") != values:  # guests hidden earlier belong to the old name
                tags[FULL] = []
    return {k: v for k, v in tags.items() if t.get(k) != v}


def mixed_levels(songs, want):
    """Whether songs that become one album were leveled as different ones, so it has to be measured again."""
    levels, changed = set(), False
    for d in {p.parent for p in songs}:
        for p in d.iterdir():
            if p.suffix.lower() not in KINDS or p.name.startswith("."):
                continue
            try:
                t = Track(p)
            except Exception:
                continue
            name = t.get("album")
            if p in songs:
                changed |= name != [want["album"]]
            elif name != [want["album"]]:
                continue
            levels.add(tuple(t.get(RG[2])))
    return changed and len(levels) > 1


def app_edit(library, listing, opt):
    """Changes details of songs: {"songs": [paths], "set": {"title" | "artist" | "album" | "albumartist" | "track" | "disc" | "year" | "genre": text}, "preview": bool, "picks"}.
    An empty text takes the tag out. With "preview" it only tells what would change."""
    req = json.loads(Path(listing).read_text(encoding="utf-8"))
    songs = own_songs(library, req["songs"])
    want = {k: typed(k, v) for k, v in req["set"].items() if k in EDITS}
    if not want:
        raise Halt("Change something first.")
    if len(songs) > 1 and "title" in want:
        raise Halt("Titles are changed one song at a time.")
    if req.get("preview"):
        rows, problems = [], []
        for n, p in enumerate(songs, 1):
            if STOP.is_set():
                return
            progress(f"Reading song {n} of {len(songs)}", n, len(songs))
            try:
                if reason := why_locked(p):
                    raise RuntimeError(reason)
                t = Track(p)
                tags = edited(t, want)
            except Exception as x:
                problems.append(f"{short(p, library)}: {x}")
                continue
            lines = [[EDITS[k], shown(t, k), text] for k, text in want.items() if any(x in tags for x in KEYS.get(k, [k]))]
            if lines:
                rows.append({"path": str(p), "file": p.name, "changes": lines})
        emit(type="edits", songs=rows, same=len(songs) - len(rows) - len(problems), problems=problems)
        return
    again = "album" in want and mixed_levels(set(songs), want)

    def change(t):
        tags = edited(t, want)
        if again:
            tags |= {k: [] for k in RG[2:] if t.get(k) not in ([], ["n/a"])}
        return tags, None
    finish(library, change_songs(library, songs, change, opt, "Changing", renamed="artist" in want), req)


def app_covers(listing):
    """Covers to choose from: {"artist", "album"} or {"text"}. The likeliest come first, each with a small copy to show."""
    req = json.loads(Path(listing).read_text(encoding="utf-8"))
    artist, album = req.get("artist", ""), req.get("album", "")
    text = " ".join((req.get("text") or re.sub(r"[\(\[].*?[\)\]]", "", f"{artist} {disc_in(album)[0]}")).split())
    if not words(text):
        raise Halt("Type an artist or album to look for.")
    progress("Looking for covers")

    def ask(site):
        try:
            return list(results(site, json.loads(fetch(SITES[site] + urllib.parse.quote(text)))))
        except Exception:
            return None
    with cf.ThreadPoolExecutor(8) as pool:
        answers = dict(zip(SITES, pool.map(ask, SITES)))
        want = set(words(text))
        found = []
        for site, albums in answers.items():
            for place, (a, t, pic, small, _) in enumerate(albums or []):
                score = len(want & set(words(f"{a} {t}"))) / len(want) + (same_artist(artist, a) if artist else 0) + (same_album(disc_in(album)[0], t) if album else 0) - place / 100
                found.append((score, pic, small, a, t, site))
        found = sorted({x[1]: x for x in found}.values(), key=lambda x: -x[0])[:24]
        for x, small in zip(found, pool.map(lambda x: small_online(x[2]), found)):
            if small:
                emit(type="cover", url=x[1], thumb=small, artist=x[3], album=x[4], site=x[5])
    emit(type="covers", text=text, failed=[site for site, albums in answers.items() if albums is None])


def app_cover(library, listing, opt):
    """Gives songs the cover the person chose: {"songs": [paths], "url" or "file"}."""
    req = json.loads(Path(listing).read_text(encoding="utf-8"))
    songs = own_songs(library, req["songs"])
    progress("Getting the cover")
    try:
        if req.get("file"):
            if os.stat(req["file"]).st_size > 60_000_000:
                raise Halt("That picture is too large. Choose one under 60 MB.")
            data = Path(req["file"]).read_bytes()
        elif req["url"].startswith("https://"):
            data = fetch(req["url"])
        else:
            raise ValueError("not a web address")
    except (OSError, ValueError) as x:
        raise Halt("Couldn't open that picture." if req.get("file") else "Couldn't download that cover. Check your internet connection and try again.") from x
    side, plain = inspect(data) or (0, False)
    if not side:
        raise Halt("That file isn't a picture this app can read. Use a JPEG, PNG or WebP.")
    turned = Image.open(io.BytesIO(data)).getexif().get(274, 1) != 1  # a photo from a phone, stored on its side
    cover = data if plain and side <= opt.size and not turned else shrink(data, opt.size)
    only_one()
    j, problems = Journal(library), []

    def save(path, new):
        old = path.read_bytes() if path.exists() else None
        if old != new:
            j.log(do="file", path=str(path), old=j.keep(old) if old is not None else None, new=sha(new), made_dir=not path.parent.exists())
            write_file(path, new)

    opt.offline, wanted = True, set(songs)
    for d in dict.fromkeys(p.parent for p in songs):
        try:
            files = sorted(f for f in os.listdir(d) if f[0] != "." and Path(f).suffix.lower() in KINDS and not (d / f).is_symlink())
            a = next((a for a in read_folder(d, files, opt, []) if a.alone and any(s.path in wanted for s in a.songs)), None)
            if side > opt.size:  # the full picture, for a player with a bigger screen later
                save(d / "Artwork" / f"Original cover {sha(data)[:6]}{ {'image/png': '.png', 'image/webp': '.webp'}.get(mime(data), '.jpg') }", data)
            if a:
                jpegs = [p.path for p in a.loose if p.path.suffix.lower() in (".jpg", ".jpeg")]
                for p in jpegs or [a.loose[0].path.with_suffix(".jpg") if a.loose else d / "folder.jpg"]:
                    if p.exists() and (reason := why_locked(p)):
                        raise RuntimeError(f"{p.name}: {reason}")
                    save(p, cover)
        except Halt as x:
            problems.insert(0, str(x))
            break
        except Exception as x:
            problems.append(f"{short(d, library)}: the folder's picture wasn't changed ({x})")

    def change(t):
        old = t.pics()
        front = next((i for i, (typ, d) in enumerate(old) if typ == 3 and inspect(d)), next((i for i, (_, d) in enumerate(old) if inspect(d)), None))
        new = [(3, cover)] + [p for i, p in enumerate(old) if i != front and p[0] != 3 and sha(p[1]) != sha(cover)]
        return {}, None if [(ty, sha(d)) for ty, d in old] == [(ty, sha(d)) for ty, d in new] else new
    changed, more = change_songs(library, songs, change, opt, "Adding the cover to", j=j)
    finish(library, (changed, problems + more), req)


def app_main(opt):
    global JSON
    JSON = True

    def listen():  # the app writes "stop", or closes the pipe by quitting
        sys.stdin.readline()
        STOP.set()

    threading.Thread(target=listen, daemon=True).start()
    try:
        library = check_library(opt.folder)
        opt.hidden = hidden_names(library) if opt.feat == "on" else {}
        if opt.app == "scan":
            app_scan(library, opt)
        elif opt.app == "undo":
            undo(library)
        elif opt.app == "artist":
            app_artist(library, opt.list, opt)
        elif opt.app == "combine":
            app_combine(library, opt.list, opt)
        elif opt.app == "edit":
            app_edit(library, opt.list, opt)
        elif opt.app == "covers":
            app_covers(opt.list)
        elif opt.app == "cover":
            app_cover(library, opt.list, opt)
        else:
            app_apply(library, opt.list, opt)
    except Halt as x:
        emit(type="error", text=str(x), detail=fault(x))
    except Exception as x:
        emit(type="error", text=FULL_DISK if disk_full(x) else f"Something unexpected happened: {x}", detail=fault(x))
    sys.stdout.flush()
    os._exit(0)


# ---------- Terminal ----------
def show(albums, skipped, library):
    todo = 0
    for a in albums:
        lines = []
        n = lambda x: f"{len(x)} song{'s' * (len(x) != 1)}"
        if a.no_art and not a.missing:
            lines.append(f"NEW COVER: {a.online[2]}" if a.online else f"add the cover to {n(a.no_art)}")
        if a.fix_art:
            lines.append(f"fit the pictures in {n(a.fix_art)}")
        if a.fix_loose:
            lines.append("fit " + ", ".join(p.path.name for p in a.fix_loose))
        elif a.add_folder_image:
            lines.append("add folder.jpg")
        lines += [f'artist "{x}" -> "{y}" ({k})' for (x, y), k in a.renames().items()]
        if a.need_rg:
            lines.append(f"level the volume of {n(a.need_rg)}")
        if a.untidy:
            lines.append(f"make the tags of {n(a.untidy)} readable on this player")
        if a.missing:
            lines.append("! a site couldn't be searched for a cover, so try again in a few minutes" if a.unsure else "! no cover found")
        todo += a.work
        if lines or a.warnings:
            print(f"\n{short(a.path, library)}" + ("" if a.alone else f" [{a.title or 'no album'}]"))
            print(*(f"   - {x}" for x in lines + a.warnings), sep="\n")
    if skipped:
        print("\nNot included:", *(f"   - {short(p, library)}: {why}" for p, why in skipped), sep="\n")
    print(f"\n{len(albums)} albums checked, {todo} need changes.")
    return todo


def main():
    a = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    a.add_argument("folder", help="the music library")
    a.add_argument("--apply", action="store_true", help="make the changes instead of previewing them")
    a.add_argument("--undo", action="store_true", help="put back what the last run changed")
    a.add_argument("--size", type=int, default=320, help="longest side of covers in pixels (default 320)")
    a.add_argument("--feat", choices=["on", "off"], default="off", help="show featured artists in the artist tag (default off)")
    a.add_argument("--tidy", action="store_true", help="store tags the way the Echo Mini needs them")
    a.add_argument("--relevel", action="store_true", help="measure volume again even where tags exist")
    a.add_argument("--offline", action="store_true", help="do not look for covers online")
    a.add_argument("--no-covers", action="store_true")
    a.add_argument("--no-artist", action="store_true")
    a.add_argument("--no-volume", action="store_true")
    a.add_argument("--app", choices=["scan", "apply", "undo", "artist", "combine", "edit", "covers", "cover"], help=argparse.SUPPRESS)
    a.add_argument("--list", help=argparse.SUPPRESS)
    opt = a.parse_args()
    if not 100 <= opt.size <= 3000:
        sys.exit("The cover size must be between 100 and 3000 pixels.")
    if not Path(FFMPEG).exists():
        sys.exit(host.FFMPEG_HELP)
    old = SUPPORT / "Q2 Optimize"  # the app's first name
    if old.is_dir() and not STATE.exists() and not os.environ.get("DAPTIMIZER_TEST_STATE"):
        old.rename(STATE)
    if opt.app:
        return app_main(opt)
    try:
        library = check_library(opt.folder)
        opt.hidden = hidden_names(library) if opt.feat == "on" else {}
        if opt.undo:
            return undo(library)
        albums, skipped = scan(library, opt)
        if not show(albums, skipped, library) or not opt.apply:
            return
        changed, covers, problems, stopped = apply(albums, opt, library)
    except Halt as x:
        sys.exit(str(x))
    print(f"\n{'Stopped' if stopped else 'Done'}. Songs updated: {changed}. New covers found online: {covers}.")
    if problems:
        print(f"Problems: {len(problems)}", *(f"   ! {p}" for p in problems), sep="\n")
        sys.exit(1)


if __name__ == "__main__":
    try:
        main()
    except KeyboardInterrupt:
        sys.exit("\nStopped. Finished songs are complete, and --undo can put them back.")
