# DAPtimizer

Gets a music library ready for portable players (covers, artist tags, volume leveling), makes playlists, and syncs to the player's card. It's for the user and for other owners of these players. `How to use.md` is the user guide and describes how every feature should behave.

One Python engine does the work. Two apps run it as a subprocess and read one JSON object per line from stdout: SwiftUI on the Mac (`app/`), and C# with Avalonia on Windows and Linux (`desktop/`).

## Searching

Only about 40 files here are ours. The rest is bundled Python and build output, so search these paths and not the whole folder:

```
*.py players.json app/*.swift app/*.sh desktop/app/*.cs desktop/check/*.cs desktop/*.sh desktop/self_test.py tests/
```

Skip `app/tools`, `desktop/tools`, `desktop/linux/python`, any `bin` or `obj`, `DAPtimizer.app` and `desktop/DAPtimizer for *`. The big files are 900 to 1,500 lines: find the function first, then read that part.

## Engine

| File | Does |
|---|---|
| `daptimizer.py` | Covers, artist tags, ReplayGain, undo journal, library scan. Also the command line tool. The other engine files import it as `q` |
| `playlists.py` | Song index, Deezer popularity, list import, saving in each player's format |
| `sync.py` | Finds cards, plans and copies to them, sync log, brings music in from a player |
| `genres.py` | Sorts the library's genres into broad ones with kinds under them, for choosing songs. Never changes a tag |
| `fit.py` | Fits a song to one DAP while Sync copies it (cover size, artist names, tag fixes) and keeps the ready-made covers per size |
| `organize.py` | Gather music: copies songs from several places into one folder, with undo |
| `firmware.py` | Downloads and checks a firmware for one player, and copies it to the card or the player's own drive. For a Q2 it also puts the unpacked update there, which the player installs when it's restarted with two buttons held |
| `host.py` | Everything that depends on the operating system. Mac, Windows and Linux versions of the same functions |
| `players.json` | Player profiles: cover size, notes, playlist formats per firmware, and which firmware can be installed (`firmware`) |

## Apps

The same feature usually lives in both apps, so a change to one normally needs the other.

| Feature | Mac `app/` | Windows and Linux `desktop/app/` |
|---|---|---|
| Main window, running the engine | `DAPtimizer.swift` | `Main.cs`, `Library.cs`, `Engine.cs` |
| Saved DAPs, their settings and cards | `Profiles.swift` | `Profiles.cs` |
| Sidebar, DAP menu | `Sidebar.swift` | `Main.cs` |
| Music health (tiles, sorting, album grid) and details | `DAPtimizer.swift`, `Tags.swift` | `Albums.cs` |
| An artist's page | `Artist.swift` | `ArtistPage.cs` |
| Choosing covers, combining discs, optimization settings page | `Optimize.swift` | `Optimize.cs` |
| Playlists | `Playlists.swift`, `Add.swift` | `Playlists.cs`, `PlaylistPage.cs` |
| Choosing songs for a playlist | `PlaylistPicker.swift` | `Mix.cs` |
| Broad genres and their kinds | `Genres.swift` | `Genres.cs`, `PlaylistPage.cs` |
| Sync DAP, DAP music, DAP playlists | `Sync.swift` | `Sync.cs`, `SyncPage.cs` |
| Installing firmware | `Flash.swift` | `Flash.cs` |
| Gather music | `Gather.swift` | `Gather.cs` |
| Reporting errors and crashes | `Bugs.swift` | `Bugs.cs` |
| Changing an artist by dragging | `Move.swift` | search for `Move` (record in `Model.cs`) |
| Styles and color palettes | `Theme.swift` | `Look.cs`, `Ui.cs` (shared controls) |
| First-run guide | `Tour.swift` | `Guide.cs` |
| Data types | in each file | `Model.cs` |

A new Swift file must be added to the `swiftc` line in `app/build.sh`. A new engine file must be added to the `cp` line there; the desktop build picks up `*.py` by itself.

## Build

- **Mac:** `./app/build.sh` replaces `DAPtimizer.app` in this folder. Check its output for `error:`. Plain `swiftc -typecheck` reports false macro errors.
- **Windows and Linux:** `desktop/build.sh [windows|linux]`. Needs the .NET 10 SDK, or set `DOTNET` to a copy's path.
- `app/tools`, `desktop/tools` and `desktop/linux/python` go into the builds. Don't move or delete them. `app/get_tools.sh` remakes only the first, and `desktop/build.sh linux` the last. None of them are in the repository.
- Don't edit Swift or C# files while a build or check is running.

## Test

Run the ones that cover your change. They use made-up songs and simulated cards, and need `brew install ffmpeg`.

```
app/tools/python-arm64/bin/python3 -B tests/checks.py                 # engine
app/tools/python-arm64/bin/python3 -B tests/checks.py . playlists     # only checks with this word in their name
tests/app_checks.sh                                                   # Mac app code
tests/shots.sh FOLDER-WITH-SOME-ALBUMS PICTURES                       # Mac themes as pictures, and Gather
```

`desktop/check` clicks through the desktop window without a screen. It takes a folder holding `engine/` (with `python/`) and `Music/`, then optionally `details` (song details, cover size and format warnings), `daps` (saved DAPs; needs the paths of two empty test cards), `fixes` (covers, discs and settings; needs two `Skull & Bones` discs and an album without a cover), `browse` (artist page, sidebar, DAP menu and every palette), `firmware` (needs the internet and the path of an empty test card), `format` (formatting a card; needs the path of an empty test card), `sync`, `looks`, `genres` (needs songs tagged Hip-Hop, Rap, Boom Bap, Jazz and Jazz Fusion), `bugs` (error and crash reports; sends nothing) or `mix` (which songs a playlist gets; needs no songs). Set `HOME` to a folder inside it, or it refuses to run, so Gather never looks at real music.

The Windows and Linux apps haven't been run on real computers. Say so instead of calling them tested.

## Rules

- **Only Sync may write to a player or card.** There are three exceptions. One is `DAPtimizer.txt`, a small file that says which DAP a card belongs to (`tag` in `sync.py`), written only after the user said whose card it is. Another is a firmware file (`put` in `firmware.py`), copied only after the user clicked Flash, and only if it isn't made for another player. For a Q2, `put` also adds the unpacked update (`recovery-update`), for installing with the player's buttons. The third is **Format Card** (`erase` in `sync.py`): only removable drives, only after the user saw what's on the card and clicked Erase Card, and never when its files changed in between. Everything else works on the library. Keep the refusal in `check_library()` in `daptimizer.py`.
- Sync shows a preview first, asks before replacing files it didn't copy, and removes only its own unchanged files, only when that's turned on.
- Bringing music in only reads the player. Gather only reads the originals.
- Installing firmware stays simple: one Flash button that does everything, then one picture or a few steps. No Wi-Fi, no helper on the card.
- Tracking, auto sync and bringing music in are switches per player, and people must be able to turn them off.
- Never try things out on the user's real library or card. For tests set `DAPTIMIZER_TEST_STATE` to a temporary folder and `DAPTIMIZER_TEST_CARD` to a test card or `/nowhere`.
- Players are the ones in `players.json`, grouped by `maker`. Add others only when asked. `tested` on a player, and on its `firmware`, is true only after someone tried it on a real one; without it the apps say "Not yet tested". Every firmware needs its own ID, because cards are matched to a DAP by it. AI playlists are left for later.
- Each saved DAP has its own settings and cards. The library suits all of them (largest covers, fullest names), and Sync fits the copy. Loading a DAP must never change the library. A new setting that differs per DAP goes in `Dap` and in its `fit`.
- New features also go in the guide (`Tour.swift`, `Guide.cs`) and `How to use.md`. Anything a person would notice also gets a line in `CHANGELOG.md`, at the top under "Not released yet" (add that heading if it isn't there).
- Visual changes go on all three systems. Keep text large, sidebar text most of all. Words are regular, and bold only points something out: the open row, an artist's name, trouble. Modern has a dark page and an iTunes-inspired light one with real contrast; Material You has both too; Original (`retro` in the code) is Winamp on Windows XP, and should look strongly vintage.
- Colors are mixed from two per palette, the same way in `Tones` (`Theme.swift`) and `Palette` (`Look.cs`). Change both. Every palette, and any color a person picks, must leave words readable; the checks measure it.
- Bug reports are public GitHub issues that the person submits in their browser. Fill in only the kind of error and places in the code, never an error's message, which can hold a song, a path or a name. In the engine, every `emit(type="error")` passes `detail=fault(x)`. The form is `.github/ISSUE_TEMPLATE/problem.yml`; released apps link to that file name.
- The details on the right never show an album that isn't on the page.

## App data

On a Mac: `~/Library/Application Support/DAPtimizer` (undo history, card records) and `~/Library/Caches/DAPtimizer`. Don't delete the first.
