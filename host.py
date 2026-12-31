"""Everything in DAPtimizer that depends on the computer it runs on. The other files work the same on a Mac, on Windows and on Linux.

Each section has the Mac version and the Windows version of the same functions, so a change to one is easy to check against the other.
Linux uses the Mac version, except for what the last section replaces.
"""
import ctypes, errno, os, re, shutil, stat, subprocess, sys, time
from pathlib import Path

WINDOWS = sys.platform == "win32"
LINUX = sys.platform.startswith("linux")
GONE_ERRORS = (errno.EIO, errno.ENXIO, errno.ENODEV)


class InUse(RuntimeError):
    """Another program has the file open."""


OTHER_CARD = "It isn't the card you were asked about any more, so nothing was erased."
IN_USE = "Something is still using it, so nothing was erased. Close files and programs that use the card, stop music that plays from it, and try again."
HALF_DONE = "It may already be erased. If it doesn't show up any more, open {tool}, choose the card and erase it as {kind}. The system said: {why}"

if not WINDOWS:
    import fcntl, plistlib

    COMPUTER, CLOUD = "Mac", "iCloud"
    SUPPORT = Path.home() / "Library/Application Support"
    CACHE = Path.home() / "Library/Caches/DAPtimizer"
    FFMPEG_NAME, FFMPEG_ELSEWHERE, FFMPEG_HELP = "ffmpeg", "/opt/homebrew/bin/ffmpeg", "ffmpeg is needed: brew install ffmpeg"
    REPAIR = "It may need repairing in Disk Utility."
    LITTER = {".DS_Store"}  # files the system leaves in folders
    QUIET = {}  # extra settings for starting another program

    # ---------- files ----------
    def why_locked(path):
        """A plain reason this file can't be changed, or None."""
        flags = os.stat(path).st_flags
        if flags & (stat.UF_IMMUTABLE | stat.SF_IMMUTABLE | stat.UF_APPEND | stat.SF_APPEND):
            return "it's locked. In Finder, choose Get Info and untick Locked"
        if not os.access(path, os.W_OK):
            return "it's read-only"
        if not os.access(Path(path).parent, os.W_OK):
            return "its folder is read-only"

    def in_cloud(st):
        """Whether a file's contents are still online, so reading it would download it."""
        return bool(st.st_flags & 0x40000000)

    def clone(src, dst):
        """An instant copy that takes no extra room, where the drive can make one. Returns whether it worked."""
        return ctypes.CDLL(None).clonefile(os.fsencode(src), os.fsencode(dst), 0) == 0  # Apple's file system

    def duplicate(src, dst):
        if not clone(src, dst):
            shutil.copyfile(src, dst)
            try:
                shutil.copymode(src, dst)
            except OSError:
                pass

    replace = os.replace

    def discard(path):
        """Removes a temporary file, if it's there."""
        Path(path).unlink(missing_ok=True)

    def lock(path):
        """Holds a file that only one run can hold. Returns None when another run has it."""
        f = open(path, "w")
        try:
            fcntl.flock(f, fcntl.LOCK_EX | fcntl.LOCK_NB)
            return f
        except OSError:
            f.close()

    def read_back(path, size):
        """The file in pieces, from the drive itself and not from memory."""
        with open(path, "rb") as f:
            fcntl.fcntl(f, fcntl.F_NOCACHE, 1)
            while c := f.read(size):
                yield c

    def flush():
        os.sync()

    def file_name(name):
        """Changes a name this system can't store. The Mac takes every name the players take."""
        return name

    def skip_folder(name):
        return False

    def full(path):
        """The whole path, written the one way the rest of the engine compares paths."""
        return Path(path).resolve()

    def same_drive(path, device):
        return os.stat(path, follow_symlinks=False).st_dev == device

    # ---------- drives ----------
    def mounts():
        """The top folders of the connected drives."""
        return [p for n in sorted(os.listdir("/Volumes")) if not (p := Path("/Volumes") / n).is_symlink() and os.path.ismount(p)]

    mounted = os.path.ismount

    def drive(path):
        """Facts about the drive with this top folder, or None if the system can't say. `card` means a memory card or another removable drive."""
        raw = subprocess.run(["/usr/sbin/diskutil", "info", "-plist", str(path)], capture_output=True).stdout
        try:
            d = plistlib.loads(raw)
            bus = d.get("BusProtocol")
        except Exception:
            return None
        return {"id": d.get("VolumeUUID") or f"{d.get('VolumeName')}-{d.get('TotalSize')}", "name": d.get("VolumeName") or Path(path).name,
                "fs": d.get("FilesystemType"), "image": bus == "Disk Image", "card": bool(bus == "Secure Digital" or (d.get("RemovableMedia") and bus != "Disk Image")),
                "writable": d.get("WritableVolume", True)}

    def erase(path, fs, name, me):
        """Formats the drive with this top folder, and only that part of the disk, if its ID is still `me`. Returns its new top folder, or raises an OSError that says why not."""
        def ask(*args):
            r = subprocess.run(["/usr/sbin/diskutil", *args], capture_output=True, text=True)
            return r.returncode == 0, " ".join((r.stderr.strip() or r.stdout.strip()).splitlines()[-1:])
        def info(what):
            try:
                return plistlib.loads(subprocess.run(["/usr/sbin/diskutil", "info", "-plist", str(what)], capture_output=True).stdout)
            except Exception:
                return {}
        d = info(path)  # the ID and the device come from one answer, so they're about the same card
        dev = d.get("DeviceNode", "")
        if (d.get("VolumeUUID") or f"{d.get('VolumeName')}-{d.get('TotalSize')}") != me or not re.fullmatch(r"/dev/disk\d+(s\d+)?", dev):
            raise OSError(OTHER_CARD)
        for i in range(3):  # this only works when nothing has a file open, and formatting is safe only then
            ok, why = ask("unmount", dev)
            if ok:
                break
            time.sleep(1)
        else:
            raise OSError(IN_USE)
        now = info(dev).get("VolumeUUID")
        if now and d.get("VolumeUUID") and now != d["VolumeUUID"]:
            ask("mount", dev)
            raise OSError(OTHER_CARD)
        kind = {"exfat": "ExFAT", "msdos": "MS-DOS FAT32"}[fs]
        ok, why = ask("eraseVolume", kind, name, dev)
        if not ok:
            ask("mount", dev)
            raise OSError(HALF_DONE.format(tool="Disk Utility", kind="ExFAT" if fs == "exfat" else "MS-DOS (FAT32)", why=why or "no reason given"))
        for _ in range(100):  # it's connected again a moment later
            top = info(dev).get("MountPoint")
            if top and os.path.ismount(top):
                return Path(top)
            time.sleep(.2)
        raise OSError("It was erased, but it didn't connect again. Unplug it and connect it again.")

    def space(path):
        """(free, total, block size) in bytes."""
        st = os.statvfs(path)
        return st.f_bavail * st.f_frsize, st.f_blocks * st.f_frsize, st.f_frsize

    def too_broad(p):
        """Whether this folder holds much more than music."""
        return p in (Path("/"), Path("/Users"), Path("/Volumes"), Path.home(), Path("/System"), Path("/Library"), Path("/Applications"))

    def may_be_player(top):
        """Whether a drive could be a player, going by where it is. The Mac's own drive can't be."""
        return str(top).startswith("/Volumes/") or top != Path("/") and not str(top).startswith("/System/Volumes")

    def can_write(folder):
        return os.access(folder, os.W_OK)

    # ---------- errors ----------
    def drive_gone(x):
        return getattr(x, "errno", None) in GONE_ERRORS

    def drive_full(x):
        return getattr(x, "errno", None) in (errno.ENOSPC, errno.EDQUOT)

    def drive_locked(x):
        return getattr(x, "errno", None) == errno.EROFS

else:
    import msvcrt
    from ctypes import wintypes as w

    COMPUTER, CLOUD = "PC", "OneDrive or another cloud service"
    SUPPORT = Path(os.environ.get("LOCALAPPDATA") or Path.home() / "AppData/Local")
    CACHE = SUPPORT / "DAPtimizer" / "Cache"
    FFMPEG_NAME, FFMPEG_ELSEWHERE, FFMPEG_HELP = "ffmpeg.exe", "ffmpeg.exe", "ffmpeg is needed: winget install ffmpeg"
    REPAIR = "It may have a lock switch, or need repairing: right-click it in File Explorer, then Properties, Tools, Check."
    LITTER = {"desktop.ini", "Thumbs.db", ".DS_Store"}
    QUIET = {"creationflags": 0x08000000}  # CREATE_NO_WINDOW, or a black window flashes up for every song

    # The app reads UTF-8. Windows would otherwise use the PC's old code page and fail on many titles.
    for _s in (sys.stdout, sys.stderr, sys.stdin):
        if _s is not None and hasattr(_s, "reconfigure"):
            _s.reconfigure(encoding="utf-8", errors="replace")

    _k = ctypes.WinDLL("kernel32", use_last_error=True)

    def _call(name, result, *args):
        f = getattr(_k, name)
        f.restype, f.argtypes = result, args
        return f

    _GetLogicalDrives = _call("GetLogicalDrives", w.DWORD)
    _GetDriveType = _call("GetDriveTypeW", w.UINT, w.LPCWSTR)
    _GetVolumeInformation = _call("GetVolumeInformationW", w.BOOL, w.LPCWSTR, w.LPWSTR, w.DWORD, w.LPDWORD, w.LPDWORD, w.LPDWORD, w.LPWSTR, w.DWORD)
    _GetDiskFreeSpace = _call("GetDiskFreeSpaceW", w.BOOL, w.LPCWSTR, w.LPDWORD, w.LPDWORD, w.LPDWORD, w.LPDWORD)
    _CreateFile = _call("CreateFileW", w.HANDLE, w.LPCWSTR, w.DWORD, w.DWORD, w.LPVOID, w.DWORD, w.DWORD, w.HANDLE)
    _ReadFile = _call("ReadFile", w.BOOL, w.HANDLE, w.LPVOID, w.DWORD, w.LPDWORD, w.LPVOID)
    _DeviceIoControl = _call("DeviceIoControl", w.BOOL, w.HANDLE, w.DWORD, w.LPVOID, w.DWORD, w.LPVOID, w.DWORD, w.LPDWORD, w.LPVOID)
    _CloseHandle = _call("CloseHandle", w.BOOL, w.HANDLE)
    _VirtualAlloc = _call("VirtualAlloc", w.LPVOID, w.LPVOID, ctypes.c_size_t, w.DWORD, w.DWORD)
    _VirtualFree = _call("VirtualFree", w.BOOL, w.LPVOID, ctypes.c_size_t, w.DWORD)
    _SetErrorMode = _call("SetErrorMode", w.UINT, w.UINT)
    _SetErrorMode(1)  # an empty card reader gives an error instead of an "Insert a disk" window
    _BAD_HANDLE = ctypes.c_void_p(-1).value
    REMOVABLE, FIXED = 2, 3
    BUS_SD, BUS_MMC, BUS_VIRTUAL, BUS_IMAGE = 12, 13, 14, 15

    def _error():
        return ctypes.WinError(ctypes.get_last_error())

    # ---------- files ----------
    def why_locked(path):
        if os.stat(path).st_file_attributes & stat.FILE_ATTRIBUTE_READONLY:
            return "it's read-only. In File Explorer, right-click it, choose Properties and untick Read-only"

    def in_cloud(st):
        # RECALL_ON_DATA_ACCESS, RECALL_ON_OPEN, OFFLINE
        return bool(st.st_file_attributes & (0x400000 | 0x40000 | 0x1000))

    def clone(src, dst):
        return False

    def duplicate(src, dst):
        shutil.copyfile(src, dst)

    def _patiently(do):
        """Virus scanners and indexers open new files for a moment, so a refusal is tried again for about 3 seconds."""
        for wait in (.05, .1, .2, .4, .8, 1.5, None):
            try:
                return do()
            except PermissionError as x:  # 32 and 33 are in use. 5 is access denied, which is also what replacing an open file gives
                if x.winerror not in (5, 32, 33):
                    raise
                if wait is None:
                    raise InUse("it's open in another program, or Windows doesn't allow changing it. Close any program playing it and try again") from x
                time.sleep(wait)

    def replace(src, dst):
        _patiently(lambda: os.replace(src, dst))

    def discard(path):
        try:
            _patiently(lambda: Path(path).unlink(missing_ok=True))
        except (OSError, InUse):
            pass  # the next run removes it

    def lock(path):
        f = open(path, "a")
        try:
            f.seek(0)
            msvcrt.locking(f.fileno(), msvcrt.LK_NBLCK, 1)
            return f
        except OSError:
            f.close()

    def read_back(path, size):
        share, existing, no_buffering, in_order = 1 | 2 | 4, 3, 0x20000000, 0x08000000
        h = _CreateFile(str(path), 0x80000000, share, None, existing, no_buffering | in_order, None)
        if h == _BAD_HANDLE:
            raise _error()
        buffer = None
        try:
            buffer = _VirtualAlloc(None, size, 0x3000, 4)  # reading past the cache needs memory that starts on a sector boundary
            if not buffer:
                raise MemoryError
            n = w.DWORD()
            while True:
                if not _ReadFile(h, buffer, size, ctypes.byref(n), None):
                    if ctypes.get_last_error() == 38:  # end of file
                        return
                    raise _error()
                if not n.value:
                    return
                yield ctypes.string_at(buffer, n.value)
                if n.value % 512:  # only the last piece can be cut short, and reading on from there isn't allowed
                    return
        finally:
            if buffer:
                _VirtualFree(buffer, 0, 0x8000)
            _CloseHandle(h)

    def flush():
        pass  # each file is flushed as it's written, and flushing a whole drive needs an administrator

    RESERVED = {"con", "prn", "aux", "nul", "conin$", "conout$", *(f"{p}{n}" for p in ("com", "lpt") for n in "123456789\u00b9\u00b2\u00b3")}

    def file_name(name):
        name = name.rstrip(" .") or "_"
        return "_" + name if name.split(".")[0].rstrip().lower() in RESERVED else name

    def full(path):
        return Path(os.path.abspath(path))  # resolve() would turn a mapped drive such as Z: into its network address

    def skip_folder(name):
        return name.lower() in ("$recycle.bin", "system volume information")

    def same_drive(path, device):
        return not os.path.isjunction(path) and not os.path.islink(path)  # the only ways a folder can lead to another drive

    # ---------- drives ----------
    def _top(path):
        return str(path).rstrip("\\/") + "\\"

    def mounts():
        have = _GetLogicalDrives()
        tops = [f"{chr(65 + i)}:\\" for i in range(26) if have >> i & 1]
        return [Path(t) for t in tops if _GetDriveType(t) in (REMOVABLE, FIXED) and mounted(t)]

    def mounted(path):
        return os.path.ismount(path) and os.path.exists(path)  # ismount alone only looks at how the path is written

    def _bus(top):
        """(kind of connection, removable) of the drive with this letter, or (None, False)."""
        if len(top) != 3 or top[1] != ":":
            return None, False
        h = _CreateFile("\\\\.\\" + top[:2], 0, 1 | 2, None, 3, 0, None)  # asking for no access needs no administrator
        if h == _BAD_HANDLE:
            return None, False
        try:
            query, out, n = (ctypes.c_ubyte * 12)(), (ctypes.c_ubyte * 1024)(), w.DWORD()  # all zeros asks for the device descriptor
            if not _DeviceIoControl(h, 0x2D1400, query, 12, out, 1024, ctypes.byref(n), None) or n.value < 32:
                return None, False
            return int.from_bytes(bytes(out[28:32]), "little"), bool(out[10])
        finally:
            _CloseHandle(h)

    def drive(path):
        top = _top(path)
        label, fs, serial, longest, flags = ctypes.create_unicode_buffer(261), ctypes.create_unicode_buffer(261), w.DWORD(), w.DWORD(), w.DWORD()
        if not _GetVolumeInformation(top, label, 261, ctypes.byref(serial), ctypes.byref(longest), ctypes.byref(flags), fs, 261):
            return None
        try:
            total = shutil.disk_usage(top).total
        except OSError:
            return None
        bus, removable = _bus(top)
        image = bus in (BUS_VIRTUAL, BUS_IMAGE)
        return {"id": f"{serial.value:08X}-{total}", "name": label.value or f"Drive {top[:2]}",
                "fs": {"exfat": "exfat", "fat32": "msdos", "fat": "msdos"}.get(fs.value.lower(), fs.value.lower()), "image": image,
                "card": not image and (bus in (BUS_SD, BUS_MMC) or removable or _GetDriveType(top) == REMOVABLE), "writable": not flags.value & 0x80000}

    def erase(path, fs, name, me):
        """Opens the Format window of Windows for this drive, if its ID is still `me`. It needs no administrator for a memory card and asks once more itself."""
        top = _top(path)
        if (drive(path) or {}).get("id") != me:
            raise OSError(OTHER_CARD)
        u, s = ctypes.WinDLL("user32"), ctypes.WinDLL("shell32")
        u.GetForegroundWindow.restype, u.GetForegroundWindow.argtypes = w.HWND, ()
        s.SHFormatDrive.restype, s.SHFormatDrive.argtypes = w.DWORD, (w.HWND, w.UINT, w.UINT, w.UINT)
        said = s.SHFormatDrive(u.GetForegroundWindow(), ord(top[0].upper()) - 65, 0xFFFF, 1)  # the usual size, and quick
        if said >= 0xFFFFFFFD:  # an error, closed without formatting, or a drive that can't be formatted
            raise OSError("Windows didn't format it." if said != 0xFFFFFFFE else "The Format window was closed.")
        for _ in range(100):
            if mounted(top):
                return Path(top)
            time.sleep(.2)
        raise OSError("It was formatted, but it didn't connect again. Unplug it and connect it again.")

    def space(path):
        use, sectors, size, a, b = shutil.disk_usage(path), w.DWORD(), w.DWORD(), w.DWORD(), w.DWORD()
        ok = _GetDiskFreeSpace(_top(path), ctypes.byref(sectors), ctypes.byref(size), ctypes.byref(a), ctypes.byref(b))
        return use.free, use.total, sectors.value * size.value if ok else 0

    def _system_drive():
        return Path(os.environ.get("SystemDrive", "C:") + "\\")

    def too_broad(p):
        named = [os.environ.get(n) for n in ("SystemRoot", "ProgramFiles", "ProgramFiles(x86)", "ProgramData", "PUBLIC")]
        return p in (_system_drive(), Path.home(), Path.home().parent, *(Path(n) for n in named if n))

    def may_be_player(top):
        return top != _system_drive()

    def can_write(folder):
        d = drive(folder.anchor)
        return os.access(folder, os.W_OK) and (d is None or d["writable"])

    # ---------- errors ----------
    def drive_gone(x):
        # not ready, bad network path, device gone, input/output error, no such device, device not connected
        return getattr(x, "winerror", None) in (21, 53, 55, 433, 1117, 1167) or getattr(x, "errno", None) in GONE_ERRORS

    def drive_full(x):
        return getattr(x, "winerror", None) in (39, 112, 1295) or getattr(x, "errno", None) in (errno.ENOSPC, errno.EDQUOT)

    def drive_locked(x):
        return getattr(x, "winerror", None) == 19 or getattr(x, "errno", None) == errno.EROFS


if LINUX:
    COMPUTER, CLOUD = "computer", "a cloud service"
    SUPPORT = Path(os.environ.get("XDG_DATA_HOME") or Path.home() / ".local/share")
    CACHE = Path(os.environ.get("XDG_CACHE_HOME") or Path.home() / ".cache") / "DAPtimizer"
    FFMPEG_ELSEWHERE, FFMPEG_HELP = "/usr/bin/ffmpeg", "ffmpeg is needed: install it with your system's package manager"
    REPAIR = "It may have a lock switch, or need repairing with your system's disk tool."
    LITTER = {".DS_Store", ".directory"}
    PLACES = ("/media/", "/run/media/", "/mnt/")  # where desktops and people connect drives
    _MOUNTS, _BLOCK, _BY = "/proc/self/mounts", Path("/sys/class/block"), Path("/dev/disk")

    # ---------- files ----------
    def why_locked(path):
        if not os.access(path, os.W_OK):
            return "it's read-only"
        if not os.access(Path(path).parent, os.W_OK):
            return "its folder is read-only"

    def in_cloud(st):
        return False

    def clone(src, dst):
        return False

    def duplicate(src, dst):
        shutil.copyfile(src, dst)

    def read_back(path, size):
        with open(path, "rb") as f:
            os.posix_fadvise(f.fileno(), 0, 0, os.POSIX_FADV_DONTNEED)  # the file was flushed, so memory can let go of it
            while c := f.read(size):
                yield c

    # ---------- drives ----------
    def _plain(s):
        """Undoes the way the system writes spaces and accents in names of drives and folders."""
        s = re.sub(rb"\\x([0-9a-fA-F]{2})", lambda m: bytes([int(m[1], 16)]), os.fsencode(s))
        return os.fsdecode(re.sub(rb"\\([0-7]{3})", lambda m: bytes([int(m[1], 8)]), s))

    def _mounted_drives():
        """{top folder: (device, file system, options)}. A later line covers an earlier one."""
        out = {}
        with open(_MOUNTS, encoding="utf-8", errors="surrogateescape") as f:
            for line in f:
                dev, top, fs, options = line.split(" ")[:4]
                out[_plain(top)] = _plain(dev), fs, options.split(",")
        return out

    def mounts():
        return [Path(t) for t in sorted(_mounted_drives()) if (t + "/").startswith(PLACES) and os.path.isdir(t)]

    def _name(kind, dev):
        """The label or number of a drive, from the links the system keeps for each."""
        try:
            return next((_plain(p.name) for p in (_BY / kind).iterdir() if os.path.realpath(p) == os.path.realpath(dev)), None)
        except OSError:
            return None

    def _read(path):
        try:
            return path.read_text().strip()
        except OSError:
            return ""

    def drive(path):
        dev, fs, options = _mounted_drives().get(str(path), (None, None, None))
        if not dev:
            return None
        part = Path(os.path.realpath(_BLOCK / os.path.basename(os.path.realpath(dev))))
        disk = part if (part / "removable").exists() else part.parent
        image = disk.name.startswith("loop")
        try:
            total = space(path)[1]
        except OSError:
            return None
        label = _name("by-label", dev) or Path(path).name
        return {"id": _name("by-uuid", dev) or f"{label}-{total}", "name": label, "fs": {"vfat": "msdos"}.get(fs, fs), "image": image,
                "card": not image and (_read(disk / "removable") == "1" or _read(disk / "device/type") == "SD"), "writable": "ro" not in options}

    def erase(path, fs, name, me):
        """Formats the drive with this top folder, and only that part of the disk, the way the file manager does, if its ID is still `me`. Returns its new top folder."""
        dev = _mounted_drives().get(str(path), ("",))[0]
        if not dev.startswith("/dev/") or (drive(path) or {}).get("id") != me:
            raise OSError(OTHER_CARD)
        dev = os.path.realpath(dev)
        def ask(*args):
            try:
                r = subprocess.run(args, capture_output=True, text=True)
            except FileNotFoundError:
                raise OSError(f"{args[0]} is needed for this, and it isn't installed.")
            if r.returncode:
                raise OSError((r.stderr.strip() or "The system didn't say why.").splitlines()[-1])
        if not shutil.which("gdbus"):
            raise OSError("gdbus is needed for this, and it isn't installed.")
        try:
            ask("udisksctl", "unmount", "-b", dev)  # this only works when nothing has a file open
        except OSError as x:
            raise OSError(str(x) if "installed" in str(x) else IN_USE)
        now = _name("by-uuid", dev)
        if now and now != me:
            subprocess.run(["udisksctl", "mount", "-b", dev], capture_output=True)
            raise OSError(OTHER_CARD)
        node = "".join(c if c.isascii() and c.isalnum() else f"_{ord(c):02x}" for c in os.path.basename(dev))
        try:
            ask("gdbus", "call", "--system", "--timeout", "900", "--dest", "org.freedesktop.UDisks2", "--object-path", f"/org/freedesktop/UDisks2/block_devices/{node}",
                "--method", "org.freedesktop.UDisks2.Block.Format", {"exfat": "exfat", "msdos": "vfat"}[fs], f"{{'label': <'{name}'>, 'update-partition-type': <true>}}")
        except OSError as x:
            subprocess.run(["udisksctl", "mount", "-b", dev], capture_output=True)
            raise OSError(HALF_DONE.format(tool="your system's disk tool, such as Disks", kind="exFAT" if fs == "exfat" else "FAT", why=x))
        for i in range(50):
            top = next((t for t, (d, *_) in _mounted_drives().items() if os.path.realpath(d) == dev), None)
            if top:
                return Path(top)
            if i % 10 == 5:  # the file manager often does this by itself
                subprocess.run(["udisksctl", "mount", "-b", dev], capture_output=True)
            time.sleep(.2)
        raise OSError("It was erased, but it didn't connect again. Unplug it and connect it again.")

    def too_broad(p):
        s = str(p)
        return p in (Path.home(), Path.home().parent) or s in ("/", "/usr", "/etc", "/var", "/opt", "/media", "/run", "/run/media") or (s == "/mnt" and not mounted(p)) or \
            (p.parent in (Path("/media"), Path("/run/media")) and not mounted(p))

    def may_be_player(top):
        return (str(top) + "/").startswith(PLACES)


def inside(path, folder):
    """The rest of a path written with "/", if it starts with this folder. Otherwise None."""
    top = Path(folder).as_posix().rstrip("/") + "/"
    same = path.lower().startswith(top.lower()) if WINDOWS else path.startswith(top)
    return path[len(top):] if same else None
