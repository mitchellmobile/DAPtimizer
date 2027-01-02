"""Tells Aptabase that a feature was used. The apps run this only after the person said yes.

  usage.py SESSION FEATURE VERSION

FEATURE is one of the keys in usage.json, and nothing else can be sent: no songs, artists, files, folders or players.
SESSION is random, made each time the app opens and never saved. Without a key in usage.json nothing is sent.
"""
import datetime, json, os, platform, sys, urllib.request
from pathlib import Path

HOSTS = {"EU": "https://eu.aptabase.com", "US": "https://us.aptabase.com"}  # the middle part of the key says which


def system():
    """(name, version) of the operating system."""
    if sys.platform == "darwin":
        return "macOS", platform.mac_ver()[0]
    if os.name == "nt":
        return "Windows", platform.version()
    try:
        about = platform.freedesktop_os_release()
    except OSError:
        about = {}
    return "Linux", f"{about.get('NAME', '')} {about.get('VERSION_ID', '')}".strip()


def place(key):
    """Where to send to, or None. Tests send to DAPTIMIZER_TEST_USAGE on this computer, or nowhere."""
    if os.environ.get("DAPTIMIZER_TEST_USAGE") or os.environ.get("DAPTIMIZER_TEST_STATE"):
        return os.environ.get("DAPTIMIZER_TEST_USAGE")
    parts = key.split("-")
    return HOSTS.get(parts[1]) if len(parts) == 3 else None


def event(session, name, version):
    os_name, os_version = system()
    return {"timestamp": datetime.datetime.now(datetime.timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ"), "sessionId": session[:36], "eventName": name,
            "systemProps": {"isDebug": False, "osName": os_name, "osVersion": os_version[:100], "appVersion": version[:50], "sdkVersion": "daptimizer@1"}, "props": {}}


def main():
    print(json.dumps({"type": "sending"}), flush=True)  # so the app doesn't think a drive is slow
    session, feature, version = sys.argv[1:4]
    known = json.loads((Path(__file__).resolve().parent / "usage.json").read_text(encoding="utf-8"))
    name, to = known["features"].get(feature), place(known["key"])
    if not name or not to:
        return
    ask = urllib.request.Request(to + "/api/v0/events", json.dumps([event(session, name, version)]).encode(),
                                 {"Content-Type": "application/json", "App-Key": known["key"], "User-Agent": "DAPtimizer"})
    try:
        urllib.request.urlopen(ask, timeout=10).close()
    except (OSError, ValueError):
        pass  # offline, or the site is down. It isn't kept for later


if __name__ == "__main__":
    main()
