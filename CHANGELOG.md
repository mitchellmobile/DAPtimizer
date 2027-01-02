# Changelog

What changed in each version of DAPtimizer, newest first. Each version's name links to its downloads.

A DAP is a digital audio player, such as the Shanling Q2.

## Not released yet

The Windows and Linux apps have the same changes. They haven't been tried on real computers yet.

### New

- **Report a Problem:** when something goes wrong, or the app closed unexpectedly the last time, you can report it. A filled-in form opens on GitHub in your browser, and nothing is posted until you submit it. The app doesn't put song names, folder names, or your name in the report. You need a free GitHub account.
- **Not yet tested:** the app now says when a player's settings haven't been tried on a real one, under **Model** when you add or edit a DAP. Only the Shanling Q2 and Fosi Audio DAP Neo have been tried. **Install firmware** says it too for the Shanling M1 Plus and DAP Neo, because firmware has only been installed on a real Q2.

## [1.0 RC 1.3.3](https://github.com/mitchellmobile/DAPtimizer/releases/tag/v1.0-rc.1.3.3) (2027-01-01)

The Windows and Linux apps have the same changes. They haven't been tried on real computers yet.

### New

- **Broad genres in New playlist:** the **Genres** list starts with groups such as **Hip-Hop & Rap**, **Rock**, and **Jazz**. Pick a whole group, or click the arrow next to it and pick only the kinds you want. The genres in your music files stay as they are.

### Changed

- When you choose artists for a new playlist, genres no longer rule any of their songs out. The **Genres** list is hidden until **Artists** is back at **All**.

### Fixed

- A new playlist could come out empty at **Hits** or **Deep cuts** when Deezer didn't know any of the chosen artists' songs.

## [1.0 RC 1.3.2](https://github.com/mitchellmobile/DAPtimizer/releases/tag/v1.0-rc.1.3.2) (2026-12-31)

The Windows and Linux apps have the same changes. They haven't been tried on real computers yet.

### New

- **Music health:** this page replaces **All albums**. You can sort it by album title or artist, and the tiles at the top show what needs work, what's ready, and what's not included.
- **Library maintenance:** a new part of the sidebar that holds **Gather music**, **Music health**, and **Optimization settings**.
- **Sync DAP, DAP music, and DAP playlists:** three pages under your DAP. They hold the sync settings, the songs that are on your player, and the playlists that are on your player.
- **Sync several playlists together:** tick them in **DAP playlists**. Playlists that are already on your player are ticked by themselves. The app shows how much space their songs take and how much is free on the card.
- **Format Card:** erase a card from **Sync DAP**. The app first tells you what's on the card and which songs aren't in your library.
- **Why a playlist can't sync:** the line under its name says so, such as when it has too many songs for the firmware.
- **OK button** in the artist and genre lists of **New playlist**.

### Changed

- Album details open only when you pick an album, so more covers fit on the page.
- In **DAP music**, artists and albums that are already on your player are ticked by themselves.
- With a large library, **New playlist** and **DAP music** open faster, and a second library check reads only the songs that changed.

### Fixed

- Syncing a playlist now copies all of its songs. Before, songs from albums that weren't ticked were left out, and the playlist still counted as synced.
- Hydos on the Fosi Audio DAP Neo was listed as not reading playlists. It does, up to 48.
- On the Mac, stopping just after the work had finished could close the app.
- On Linux, one file with an unreadable name stopped the whole library check.
- Without internet, the library check waited at every album without a cover.
- Text was cut off in the smallest window.

## [1.0 RC 1.3.1](https://github.com/mitchellmobile/DAPtimizer/releases/tag/v1.0-rc.1.3.1) (2026-12-29)

### New

- **Install firmware:** put custom firmware on the Shanling Q2 (Q2 Pod), Shanling M1 Plus (M1+ Music), and Fosi Audio DAP Neo (Hydos), or go back to the maker's own. Only the Q2 has been tried on a real player.

### Changed

- **Better Hits playlists:** all the way at **Hits**, a new playlist takes each artist's biggest songs in order, based on Deezer's top songs.
- Every artist you choose gets at least one song, as long as the playlist has room and one of their songs fits your other choices.

## [1.0 RC 1.2](https://github.com/mitchellmobile/DAPtimizer/releases/tag/v1.0-rc.1.2) (2026-12-28)

### New

- **Three styles:** Modern, Material You, and Original, each with three color palettes or a color you pick.
- **Artist page:** an artist's covers and all their songs, album by album.
- **DAP menu:** switch, add, or edit your DAPs from the top of the sidebar.
- **Tag editor:** correct song details in the app, with undo.
- **Custom cover size** for each DAP.
- **Format check:** see which songs your DAP can't play.

### Changed

- The look is calmer, with fewer gradients and less bold text.
- When you add a DAP, you choose the company first, and then the model.

### Removed

- Importing a playlist from a CSV file. It's planned for 2.0. Pasting a list still works.

## [1.0 RC 1.1](https://github.com/mitchellmobile/DAPtimizer/releases/tag/v1.0-rc.1.1) (2026-12-28)

### New

- **14 more Shanling players**, all without Android. Their settings come from specifications, manuals, and reviews, and haven't been tried on the players themselves.
- **Review Changes** lists what will change in each album before you optimize several.

### Changed

- Models are grouped by manufacturer when you add a DAP.

## [1.0 RC 1](https://github.com/mitchellmobile/DAPtimizer/releases/tag/v1.0-rc.1) (2026-12-26)

The first public version.
