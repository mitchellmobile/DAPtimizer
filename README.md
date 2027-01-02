# DAPtimizer

DAPtimizer gets a music library ready for portable music players. It resizes album covers for the player's screen, tidies artist tags, levels the volume, makes playlists, and syncs it all to the player's card.

![DAPtimizer in its Modern, Material You and Original styles](Themes.png)

## Download

The current version is **1.0 RC 1.3.3** (release candidate 1.3.3). Get it from [Releases](https://github.com/mitchellmobile/DAPtimizer/releases).

- **Mac:** unzip it and open DAPtimizer. macOS blocks it the first time because it isn't signed with an Apple developer account. Go to System Settings, Privacy & Security, and click **Open Anyway**.
- **Windows:** unzip it and open `DAPtimizer.exe`. Windows may warn that it doesn't know the app.
- **Linux:** unpack it and start with `Read me first.txt`. You need to install FFmpeg yourself.

## Players

| Player | Covers |
|---|---|
| Shanling Q2 | 320 px |
| Shanling M0 Pura | 240 px |
| Shanling M0 Pro | 240 px |
| Shanling M0s | 240 px |
| Shanling M0 | 240 px |
| Shanling M1 Plus | 320 px |
| Shanling M1s | 480 px |
| Shanling M1 | 360 px |
| Shanling M2X | 320 px |
| Shanling M2s | 480 px |
| Shanling M3s | 480 px |
| Shanling M5 Ultra | 720 px |
| Shanling M5s | 320 px |
| Shanling M5 | 480 px |
| Shanling Q1 | 360 px |
| Fosi Audio DAP Neo | 240 px |
| Snowsky Echo Mini | 170 px |
| Android with Poweramp | 720 px |

The Shanling settings other than the Q2's come from specifications, manuals and reviews, and haven't been tried on the players yet.

## What it does

- **Covers:** finds missing ones on Apple Music or Deezer and sizes them for the player.
- **Artist tags:** can turn "Daft Punk feat. Pharrell Williams" into "Daft Punk", and back again.
- **Volume leveling:** adds ReplayGain tags. The audio itself is never changed.
- **Playlists:** make them by hand, import a list, or build one that leans toward hits or deep cuts.
- **Sync:** shows what it will copy before it touches the card.
- **Firmware:** gets a custom or original firmware ready for the Shanling Q2, Shanling M1 Plus and Fosi Audio DAP Neo, checks that it's for that player, and copies it over, all with one click. Then you start the update on the player. For the Q2, that's restarting it while you hold two buttons, and the app shows which ones.
- **Gather music:** copies songs scattered over several folders and drives into one.
- **Undo** for optimizing runs.

[How to use](How%20to%20use.md) explains every feature. The [changelog](CHANGELOG.md) lists what changed in each version.

## Status

| System | Status |
|---|---|
| Mac (macOS 15 or later, Apple or Intel) | In use |
| Windows (64-bit) | Not yet tried on a real computer |
| Linux (64-bit Intel or AMD) | Not yet tried on a real computer |

The Android and Poweramp settings haven't been tried on a real device either. Try DAPtimizer on a copy of some music first. Reports of what works and what doesn't are welcome in Issues.

## What it sends online

Looking up covers and song popularity sends artist, album and song names to Apple's and Deezer's public search. There are no accounts.

The first time it opens, the app asks whether it may share which features you use. Unless you click **Share**, it sends nothing about that. If you do, it sends the feature's name, such as Sync, the app's version, your system and its version, and a random number that's new each time the app opens. [Aptabase](https://aptabase.com) counts them and works out your country and region from your internet address. Song names, artists, files and folders are never sent. [`usage.json`](usage.json) lists every name that can be sent, and the switch is in the app's settings.

## Build it

**Mac:** needs Xcode Command Line Tools, [Homebrew](https://brew.sh) and [uv](https://docs.astral.sh/uv/).

```bash
./app/build.sh
```

The first build also makes a small FFmpeg and a private copy of Python in `app/tools`, so it takes longer.

**Windows and Linux:** both are built on a Mac, with the .NET 10 SDK and uv.

```bash
./desktop/build.sh linux
```

```bash
./desktop/build.sh windows
```

The Windows build also needs a `desktop/tools` folder, which isn't in this repository and has no script yet. It holds:

- `ffmpeg.exe` and its DLLs, from an LGPL shared build at [BtbN/FFmpeg-Builds](https://github.com/BtbN/FFmpeg-Builds)
- `python`, a 64-bit Windows Python with Mutagen and Pillow installed

**Command line only:** with uv and FFmpeg installed, this previews changes to a music folder without making any.

```bash
./daptimizer.py "/path/to/music"
```

## Test it

The tests use made-up songs and simulated cards. They need FFmpeg.

```bash
uv run --no-project --python 3.12 --with mutagen==1.47.0 --with "pillow>=11,<13" python -B tests/checks.py
```

[CLAUDE.md](CLAUDE.md) maps the code and lists the rules changes should follow. The main one: only Sync may write to a player or its card.

## License

DAPtimizer is free software under the [GNU General Public License, version 3](LICENSE) or later. The programs it bundles keep their own licenses, listed in [the Mac list](app/Third-party%20software.txt) and [the Windows and Linux list](desktop/Third-party%20software.txt).

DAPtimizer isn't made or endorsed by the makers of these players.
