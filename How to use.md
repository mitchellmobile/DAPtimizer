# DAPtimizer

An app that gets a music library ready for Shanling players that don't run Android, a Fosi Audio DAP Neo, a Snowsky Echo Mini, or an Android player or phone with Poweramp. The Mac version needs macOS 15 or later, on an Apple or Intel Mac, and nothing else has to be installed. There are also versions for Windows and Linux; see the end.

**To use it:** open DAPtimizer, choose your music folder, set up your DAP (your portable player), then optimize one album, several (hold Command) or all of them. For one album, click **Apply to This Album**. For more, click **Review Changes**: it lists what will change in each album, and nothing happens until you click **Apply**. If you use Swinsian, quit it first.

The music folder can be on the Mac or an external drive. Optimizing only works on your library, never on a player or its card. Only **Sync** writes music to a card, and only **Format Card** erases one. Sync can also bring music from a player into your library if you turn that on.

**The first time on another Mac:** the app isn't signed with an Apple developer account, so macOS blocks it. Try to open it once, then go to System Settings, Privacy & Security, and click Open Anyway.

**The guide:** the first time the app opens, a short guide points out each part. You can skip it. To see it again, open the **Help** menu and choose **Show the Guide**.

**What it does**

Each of these can be changed or turned off on the **Optimization settings** page, described below.

- **Covers:** sizes them for the player, 320 px for the Q2 (other Shanling players are listed below), 240 px for the DAP Neo, 170 px for the Echo Mini and 720 px for Android with Poweramp. If an album has no cover, it looks on Apple Music, then Deezer, and only uses the same album. If one of them can't be searched, for example because it's had too many searches, the album says so; check again a few minutes later. If nothing matches, you can choose a cover yourself. Back covers and other pictures are kept, at the smaller size. Originals go in the album's `Artwork` folder, and smaller covers are always made from them.
- **Artist names:** shows just the main artist, so "Daft Punk feat. Pharrell Williams" becomes "Daft Punk". You can bring the full names back at any time. Song titles are not touched.
- **Tags for the Echo Mini:** songs for that player also get fixes for MP3, WAV and DSD tags stored as UTF-8 text, which the player can't read. In FLAC and OGG files it moves the title, artist and album ahead of very long tags such as lyrics, which can restart the player. No tag text is lost.
- **Volume leveling:** adds ReplayGain tags for each song and album. Existing song volumes are kept. All songs of an album share one album volume, so when you add a song or a disc, or the songs in an album's folder disagree, the album volume is measured again and updated in all of them. The music itself is never changed, and that is checked for every song.

It updates FLAC, MP3, M4A, WAV, AIFF, OGG, Opus, WMA, APE and DSD (DSF and DFF) files. Anything it leaves out is listed under **Not included** in **Music health**. The Echo Mini itself doesn't play AIFF or Opus files.

If you have several DAPs, your library stays the same for all of them. Sync fits each song to the DAP it's copied to.

**Undo** (the arrow at the top) puts back the last run, even if songs were moved or renamed inside the library since. Press it again for the run before that. Covers, artists and volume tags you've changed since that run are kept, and listed when it's done. Runs made before this was added can't tell, so undoing one of those also reverses later edits; the app says so first.

## Your DAPs

Each player you own can be saved with its own name, such as "Gym Q2". The menu at the top left shows the one that's loaded. Click it to see all your DAPs, then pick another to load it, or choose **Add a DAP** or **Edit**. If you used the app before it had this, your player and settings became your first DAP.

**What each DAP keeps:** its name, model and firmware, its cover size, artist names and tag settings, its cards, and the music you chose for it.

**Cards:** connect a card and the app loads the DAP it belongs to. The first time, it asks **Which DAP is this card for?** Pick one, add a new DAP, or choose **It's Not a DAP** for an ordinary drive. A card belongs to one DAP, and a DAP can have several cards. To undo the choice, edit the DAP and click **Unlink**.

**The file on the card:** after you've said whose card it is, the app puts a small text file on it, `DAPtimizer.txt`, with the DAP's name, model and firmware. That way the card is recognized on other computers too. Your music doesn't need the file, and unlinking the card removes it. The app asks again if the file, its own notes and the player's own folders don't agree, so a Q2's card isn't fitted for another player by mistake.

**Covers and names:** you choose a cover once, and every DAP gets it in its own size.

- Songs in your library hold the largest size any of your DAPs needs. The full-size original stays in the album's `Artwork` folder.
- The app keeps a small set of ready-made covers for each size, in its own folder and not with your music. It makes them again if they're lost.
- Sync puts the right cover, artist name and tags in each song as it copies it. The file in your library doesn't change, and neither does the sound.
- If you add a DAP that needs larger covers, optimize your library once. The app tells you when you add it. Your other DAPs keep their own size, but the changed songs are copied to them again at their next sync.
- Volume leveling is the same for every DAP.

Removing a DAP removes its name and settings from the app, and nothing from the player or your library.

## Shanling players

When you add a DAP, choose its **Company** first. The **Model** list then shows only that company's players. These are the Shanling players, besides the Q2:

| Covers | Players |
|---|---|
| 240 px | M0 Pura, M0 Pro, M0s, M0 |
| 320 px | M1 Plus, M2X, M5s |
| 360 px | M1, Q1 |
| 480 px | M1s, M2s, M3s, M5 |
| 720 px | M5 Ultra |

Sizes come from each player's screen, because Shanling doesn't publish a cover limit. These settings come from specifications, manuals and reviews, and haven't been tried on the players yet, so the app shows **Not yet tested** under the model. The Snowsky Echo Mini and Android with Poweramp show it too. Playlist import isn't confirmed for the M0 Pura, M0s, M1s and M5 Ultra, and opening playlists from folders isn't confirmed for the M1, M2s and M5. The app says so next to the playlist. For a Shanling that runs Android, choose **Android with Poweramp**.

## Installing another firmware

You can put custom firmware on some players, and go back to the maker's own. Click **Flash**, and the app downloads the firmware, checks it, copies it over and ejects the drive. Then you start the update on the player.

| Player | Custom firmware | The maker's own |
|---|---|---|
| Shanling Q2 | Q2 Pod | From Shanling's page |
| Shanling M1 Plus | M1+ Music | From Shanling's page |
| Fosi Audio DAP Neo | Hydos | From Fosi's page |

**Before you start:** charge the player and back up its card. If an update is interrupted, the player may not start any more. The player's maker doesn't support custom firmware.

**On a Q2**

1. Plug in the Q2 with its memory card in it.
2. Open the menu at the top left and choose **Install firmware**.
3. Click **Flash**. Wait until the app says that the card is ejected.
4. Unplug the Q2 and turn it off. Then hold « (the left side of the wheel) and the centre button together until the screen lights up. The app shows a picture of the two buttons.
5. The Q2 installs the firmware by itself and restarts. Leave the card in, and don't turn it off until it's done.
6. Click **It's Installed**. The app then saves playlists the way that firmware reads them.

If the Q2 starts as usual instead, turn it off and try again, pressing « first. This works with either firmware, and also if the Q2 doesn't start any more. You can also start the update from the player's menu, under **System settings**, **System Update**, **TF card update**.

**On other players**

**Flash** works the same way. On an M1 Plus, you then start the update from the player's menu. On a DAP Neo, pick what it runs today under **On it now**, because that decides where the file goes and how the update starts. With Fosi's firmware, connect the player itself: it shows up as a drive named DAP Sys. The app shows the steps for your player.

**Going back to the maker's own firmware**

Under **Install**, pick the maker's own. Click **Open Its Page**, download the firmware there, and click **Choose the File**. You don't have to unzip it. Then click **Flash**.

- **If a sync is running,** Flash waits until it's done.
- **Wrong files are refused.** Shanling's updates say which player they're for, so the app won't copy an M1 Plus update to a Q2. It also won't use a damaged file, or a card that belongs to another DAP. If a file doesn't say which player it's for, the app tells you and asks you to confirm where you got it.
- **Your music isn't touched.** An older firmware file on the card is replaced, so the player can't take the wrong one. On a DAP Neo, the app asks first, because an `.img` file may be something else.
- **kanofw on a DAP Neo** can't be replaced from here. Go back to Fosi's own firmware first, with the steps on kanofw's page.
- **If the player doesn't start,** click **If something goes wrong** for its recovery steps.

Hydos doesn't run on the Q2. The Q2 Pod, M1+ Music and Hydos downloads have been checked with this app. On a real Q2, Q2 Pod 2.1.4 was installed over Shanling's V1.39 with the buttons. No firmware has been installed on a real M1 Plus or DAP Neo with it yet, and the app says **Not yet tested** before you click **Flash**.

## Optimization settings

Open **Optimization settings** in the sidebar, under **Library maintenance**. The top part is for the DAP that's loaded, and the bottom part is for your whole library. Changing a setting only updates what the app suggests; your music changes when you apply the changes or sync.

For each DAP:

- **Covers:** turn fitting on or off, and pick a size. **Fit my DAP** is the usual choice. For a size that isn't listed, pick **Custom size**, type a number from 100 to 3000 and click **Use This Size**. Larger covers make files bigger, and very large ones can restart some players.
- **Artist names:** **Main artist only**, **Show featured artists**, or **Leave names as they are**.
- **Tags:** **Make tags simple to read** makes the Echo Mini's tag fixes for other players too. It's always on for the Echo Mini.

For your whole library:

- **Missing covers:** choose whether to look for them online.
- **Volume:** turn leveling on or off. **Measure Again** measures every song and replaces volume tags made by other programs too.

## Choosing a cover yourself

Click an album, then **Choose Cover**. You can also right-click the album.

- The window shows covers from Apple Music and Deezer. Pick one, or change the words at the top and click **Search**.
- To use your own picture, click **Use My Own Picture** or drag one into the window. Windows and Linux take JPEG, PNG and WebP pictures. The Mac also takes others, such as an iPhone's HEIC photos.

Click **Use This Cover** to put it in every song of the album. Each DAP gets it in its own size. The full-size picture is kept in the album's `Artwork` folder. Undo puts the old cover back.

## Music health

Open **Music health** in the sidebar, under **Library maintenance**, to see how your library is doing. The tiles at the top show counts. Click one to choose what's listed below:

- **All music:** every album in your library.
- **Needs work:** albums the app can optimize.
- **Ready:** albums with nothing left to do.
- **Needs attention:** albums the app couldn't finish. This tile only shows up when there are any.
- **Not included:** files the app leaves as they are, and why.

To change the order of the albums, choose **Album title** or **Artist name** next to **Sort by**. The app remembers your choice.

Click an album to open its details on the right. To close them, so more covers fit, click the **X** at the top or press Esc. To pick several albums, hold Command (Ctrl on Windows and Linux) and click each one.

## Looking at one artist

Click an artist in the sidebar to see their name, their covers and all of their songs, sorted by album. Click a cover or a song to open the album's details on the right, and click it again to close them. The details close when you go to a page that doesn't have that album.

To hide the artists, click **Artists** in the sidebar. Click it again to bring them back. **Library maintenance** and **Playlists** work the same way, and the app remembers what you hid.

## Editing song details

You can change the title, artist, album, album artist, track, disc, year and genre of one song or many.

1. Open the details:
   - **One song:** click its album, open the song in the panel on the right and click **Edit**.
   - **An album:** click **Edit Details** in the panel, or right-click the album.
   - **Several albums:** pick them, then click **Edit Details**.
2. Type what you want to change. With several songs, a field that says **Different in these songs** keeps each song's own text unless you type in it. The title can only be changed for one song at a time.
3. Click **Preview Changes**. You see the old and new text for each song, and nothing has changed yet.
4. Click **Save to Songs**, which also shows how many songs change.

To take a tag out, empty its field. A song always keeps a title, artist and album. Type a year as four digits, such as 1999, or as a full date, such as 1999-05-31.

Only the tags change. The files keep their names and folders. **Undo Last Run** puts the old text back. If the songs join an album that was leveled at a different volume, the app suggests measuring that album again. Songs already on a player are updated at the next sync.

## Combining discs into one album

Some albums come as separate discs, such as "Skull & Bones (1)" and "Skull & Bones (2)", and players show those as two albums. When the app thinks an album is one of several discs, it says so in the panel on the right. Click **Combine Discs** there, or pick several albums yourself and click **Combine into One Album**.

Check the order and the name, then choose:

- **One disc:** the songs are numbered straight through, from 1 to the last.
- **One album, several discs:** each disc keeps its own song numbers.

Only the tags change, and the files stay in their folders. Optimize the album afterwards so all its songs share one volume level. If it's already on your player, the next sync updates it. Undo takes the discs apart again.

An album that already shows as one but has several discs can also be numbered straight through, with the same button.

## Choosing how the app looks

Click the gear at the top right, or choose **Settings** in the DAPtimizer menu.

1. Pick a style:
   - **Modern** is clean and quiet, on a dark page or a white one like the iTunes of old.
   - **Material You** has soft colors and round shapes, like Android.
   - **Original** looks like Winamp on Windows XP: title bars, a glowing display, beveled grey buttons, LED meters and the Tahoma typeface. It's always dark.
2. For Modern and Material You, pick a **Light** or **Dark** page.
3. Pick one of the style's three color palettes, or **Your color** to choose any color you like. If a color would be hard to read, the app makes it lighter or darker.

The change is immediate. The app remembers the colors of each style.

## Bringing your music together

If your music is spread over several folders and drives, open **Gather music** in the sidebar, under **Library maintenance**. You don't have to use it.

1. Tick where to look. The usual places and your connected drives are listed, and **Add a Folder** adds any other.
2. Choose the one folder everything should go into. It can be your library or a new folder.
3. Click **Look for Music**. You see what it found, and nothing is copied yet. Songs you already have and extra copies of the same song are left out. Songs without tags are listed separately and start unticked.
4. Untick what you don't want, then click **Copy Into One Folder**. New albums go in Artist, Album, `01 Title`.

The originals are never moved, changed or deleted, so you need room for the copies. **Undo Last Copy** removes the copies again, except ones you've changed since or whose original is gone.

## Android with Poweramp

Covers are 720 px, which suits a player or phone with an HD (720p) screen, common on older Snapdragon 660 class devices. On a Full HD screen they look slightly soft.

- **Copying:** use a memory card in the device, connected to the computer through a card reader. A Mac can't open an Android device's own storage over USB.
- **Playlists** are saved as M3U8 files in `Playlists` on the card. In Poweramp, include both the `Music` and `Playlists` folders in its music folders, then rescan.
- **Volume:** turn on Replay Gain in Poweramp's audio settings to use the volume leveling.

This player's settings come from Poweramp's forum and haven't been tried on a real device yet.

## If macOS asks for permission

The first time you open the app, and again after an update, macOS may ask whether DAPtimizer can use your music folder or a card. Click **Allow**. The question is a small window that can end up behind others. The app reminds you to look for it if something takes long to answer.

If you clicked Don't Allow, open System Settings, then Privacy & Security, then Files and Folders, and turn it on for DAPtimizer.

## Reporting a problem

When something goes wrong, the message has a **Report a Problem** button. If the app closed unexpectedly, it offers to report that the next time you open it. You can also report something at any time: on a Mac, open the **Help** menu and choose **Report a Problem**. On Windows and Linux, click the gear and then **Report a Problem**.

1. A form opens on GitHub in your browser. You need a free GitHub account.
2. Describe what happened. If the app showed a message, type it there.
3. Check the details that the app filled in, and submit the form.

Nothing is posted until you submit it. Reports are public, so the app fills in only its version, your system, your player's model and firmware, and where in the code the error was. It leaves out the message itself, because that can name a song or a folder.

## Checking an album's tags

Click an album to see its songs in the panel on the right, each with the tags that are in the file now: title, artist, album, album artist, track, disc, year, genre, volume and cover size. **Hide All** folds them away, and clicking a song opens just that one. A yellow triangle marks a missing title, artist, album or track number, a track number used twice, or an album name that differs from the other songs. To change them, see **Editing song details**.

## Moving music to another artist

Drag an artist or album onto another artist to change who it's listed under. For example, drag "Curren$y x The Alchemist" onto "Curren$y". You can do this in two places:

- **Sidebar:** drag an artist from the Artists list, or an album cover, onto an artist in the list.
- **DAP music:** drag an artist or album onto another artist in the list.

You can also right-click an artist or album and choose **Change Artist** to type a name.

The app shows how many songs will change and asks first. It changes the artist and album artist tags. Song titles, guests in the artist tag and the files' folders stay as they are. On a compilation, songs by other artists keep their own artist.

To reverse it, use **Undo Last Run** on the **Music health** page. You can't move music while a sync is running. Songs already on a player show as changed and are updated at the next sync.

## Playlists

**Make your own** in any of these ways:

- **Drag** a song, album or artist onto **New playlist** in the sidebar to start one, or onto a saved playlist to add to it. You can also drop onto the playlist that's open. Songs come from the list under an album, on the right.
- **Right-click** a song, album or artist and choose **Add to Playlist**. Hold Command to select several albums first.
- **Search** at the top of a playlist, tick the songs you want and click **Add Songs**, or **Add All**.

Drag songs in the list to change the order. Give a new playlist a name and click **Save**. To rename a saved playlist, open it, change the name and click **Save**. A `/` in a name is saved as `-`. Adding to a saved playlist saves it right away, and **Undo** shows for a few seconds. If that playlist has changes you haven't saved, or lists songs you don't have, it waits for you to click **Save**. A song that's already in the playlist isn't added twice.

**New playlist** builds one from songs you own. Choose the number of songs or minutes, artists or genres, years and the most songs per artist, then slide between **Hits** and **Deep cuts**. Swap or remove songs, or search at the top to add your own, before you save.

- **Popularity** comes from Deezer. Click **Look Up Popularity** once; it sends artist, album and song names, nothing else. A song is a hit or a deep cut compared with the same artist's other songs. Songs Deezer doesn't have get no label.
- **All the way at Hits**, the playlist takes the biggest songs in order, by Deezer's list of each artist's top songs and its own "100%" playlist for the artist. With several artists, everyone's biggest hit comes first, then everyone's second, and so on. **Swap** offers one of the next biggest. Anywhere else on the slider there's some chance in what gets picked.
- **Artists or genres:** pick a few artists and the slider does the rest. Genres don't matter then, so that choice goes away. To make a mix by genre, leave **Artists** at **All**.
- **Genres** come in broad groups, such as **Hip-Hop & Rap**, **Rock** or **Jazz**. Tick one to use everything in it. To narrow it down, click the arrow next to it and tick only the kinds you want, such as **Boom Bap** or **Jazz Fusion**. **General** holds the songs marked with nothing narrower than the group itself, and **Hip-Hop** and **Rap** count as the same genre. Names the app doesn't know go under **Other**. The groups are only for choosing: the genres in your music files stay as they are.
- **Artists you choose** each get at least one song, wherever the slider is, as long as the playlist has room for them all. **Most per artist** still limits the rest, so raise it if a playlist comes out short.
- **Import a list** takes pasted lines like `Artist - Title`, an M3U or text file, or a link to a public Deezer playlist. It finds the songs you own and lists the ones you don't. Spotify links and CSV files don't work, so paste the song list as text.
- **Firmware**, next to Save, decides the format. Pick the one your player runs:

| Player | Firmware | Saved in |
|---|---|---|
| Shanling Q2 | Q2 Pod | `_explaylist_data`, relative paths |
| Shanling Q2 | Shanling's own | `_explaylist_data`, `A:\` paths |
| Shanling M0 Pura, M0 Pro, M0s, M0, M1 Plus, M1s, M2X, M5 Ultra, M5s, Q1 | Shanling's own | `_explaylist_data`, `A:\` paths. Import them on the player afterwards |
| Shanling M1 Plus | M1+ Music | `_explaylist_data`, `A:\` paths. Import them on the player afterwards (not confirmed yet) |
| Shanling M1, M2s, M3s, M5 | Shanling's own | `Playlists`, relative paths. Open them from the folder browser |
| DAP Neo | Community Edition | `Playlists`, up to 150 songs from 32 folders |
| DAP Neo | kanofw | `Playlists`, up to 512 songs |
| Echo Mini | Snowsky's own, 4.0.0 or later | `Playlists`, full paths from the top of the card (folder not confirmed by FiiO) |
| Echo Mini | EchoPod | `Playlists`, relative paths |
| DAP Neo | Fosi's own | No playlist support listed by Fosi |
| DAP Neo | Hydos | `Playlists`, relative paths. The player reads up to 48 playlists |
| Android | Poweramp | `Playlists`, relative paths, M3U8 |

Playlists are saved in your music folder. To put one on your player, connect it, open the playlist and click **Sync to Player**. You can also right-click it in the sidebar, or click **Sync** beside it on the **DAP playlists** page. You'll see what will be copied first. Only that playlist and any of its songs that are missing or out of date are copied, nothing is removed, and your other choices for the player stay as they are. A full **Sync** copies all your playlists when **Copy my playlists** is on, with all of their songs, even from albums you haven't ticked in **DAP music**. If they don't all fit, the check says how much room is missing. Turn off **Copy my playlists** and sync only the playlists you want.

**On the Shanling Q2, import playlists after every sync that adds or changes one.** The Q2 doesn't pick them up from the card by itself:

1. Eject the card and put it back in the Q2.
2. Run **Update Library**, if songs changed.
3. Open **Library**, then **Playlists**, and choose **Import Playlists**. In Q2 Pod's Classic themes it's under **Select Playlists**. If playlists show as covers, hold Play/Pause on one to find it.

An import replaces playlists with the same name, including changes you made to them on the Q2. Long playlists take a while, so wait for **Importing** to disappear.

The playlist goes in the folder that the selected player and firmware read, listed above. If the player you've connected isn't the DAP that's loaded, the app stops and tells you which one to load.

## Sync

**Sync** copies your music and playlists to the player's card, in folders the player can read.

1. Optimize your library first, for missing covers and even volume. Covers, artist names and tags are fitted to the DAP as songs are copied.
2. Connect the player or its card, and click **Sync DAP** at the top left, under your DAP. The card has to be exFAT or FAT32.
3. Pick your firmware and what to sync. **Everything** takes your whole library. **Choose** takes the artists and albums you tick in **DAP music**.
4. Click **Check the Card**. It lists what would be copied or replaced. Nothing changes yet. The first check can take a few minutes on a full card.
5. Click **Sync**, or **Back to Settings** to change something first. When it's done, click **Eject**. The app tells you which update to run on the player.

- **Songs already on the card** stay in the folders they're in, so nothing is copied twice. If your library's version is different, it replaces the card's, unless you turn off **Update songs already on the card**. The app asks first if it didn't copy those files itself. Replaced files can't be brought back.
- **Songs your player can't play** are named before anything is copied. A kind of file the player doesn't support, such as Opus on an Echo Mini, is left out. A song past the quality its maker lists, such as 384 kHz on a player that goes up to 192, is still copied, because some play anyway. The quality check covers the Echo Mini, Q2, M0, M0 Pro and M0 Pura with the maker's own firmware. The app doesn't know the limits of other players, so it doesn't warn about them.
- **Folders:** new songs go in `Music`, either in the same folders as your library or as Artist, Album, `01 Title` (`2-01 Title` on a second disc).
- **Playlists** are rewritten to match where the songs are on the card. A working playlist you put on the card yourself is kept. One that finds none of its songs is replaced.
- **Nothing is removed** unless you turn on **Remove what I no longer sync**, and then only files the app copied and that haven't changed since.
- **Hidden `._` files** that macOS adds, which can crash the Q2's Playlists screen, are cleared next to everything it copies.
- If you stop it, or the card or your library's drive is disconnected, sync again and it carries on.
- **FAT32 cards** don't store the time zone, so times on them shift when your Mac's clock or time zone changes. The app allows for that and still recognizes the songs it copied.

### See what's on your player

Two pages under **Sync DAP** show how your player compares to your library, plugged in or not. The numbers beside them in the sidebar count what's on the player now. Click a tile at the top of either page to choose what's listed.

- **DAP music** lists your artists and albums, and whether they're on your DAP (your portable player), partly on it or not on it. The tiles are **All music**, **On your DAP**, **Not on your DAP** and **Waiting to sync**. **Waiting to sync** is what the next sync would add, update or remove, so new songs are in **Not on your DAP** as well.
- **DAP playlists** lists your saved playlists. **On your DAP** means the player has the playlist as it is now. **Changed since sync** means the player has an older version, or not all of its songs. **Not synced yet** means it isn't on the player. **Can't sync** means the player can't have it, and the line under its name says why. For example, it has too many songs for the firmware, or the card has its own playlist with that name.

**Review and Sync** at the bottom shows what would be copied before anything is. In **DAP playlists**, it takes the playlists that aren't up to date with their songs, and leaves the rest of the player alone. To copy just one, click **Sync** beside it. To copy several together, tick them first: the button then takes only those, with all of their songs. A playlist that's already on your DAP is ticked by itself. Above the list you see how many songs they have, about how much has to be copied, and what's free on the card. A song that's in two of them is copied once.

The lists are what the app saw last time, so changes made by something else show up at the next check. Both pages need **Track what's synced**.

### Format a card

To erase a card and start fresh, connect it, open **Sync DAP**, and click **Format Card…** under **Card and firmware**. Before anything is erased, the app tells you how many songs and other files are on the card, and how many of those songs aren't in your library. To keep those songs, cancel and use **Bring music in from this player** first.

If something still uses the card, such as a song that's playing from it, the app says so and erases nothing. A card without a name is called MUSIC afterwards.

**Formatting erases everything on the card and can't be undone.** Your library isn't changed. The card keeps its format, exFAT or FAT32, and the app still knows which DAP it belongs to and how you sync it. On Windows, the Format window of Windows opens, and you click **Start** there. On a player that shows up as a drive, the player's own files on that drive are erased too.

The app only formats memory cards and other removable drives, never the drive your library is on.

### Three switches for each player

Each player keeps its own settings, so a friend's player can work differently from yours.

- **Track what's synced** (on to start with) remembers which songs and playlists are on this player, for **DAP music** and **DAP playlists**. When you connect the player, the app tells you what's waiting and asks if you want to review and sync. Turn it off for a player you don't want remembered, such as a friend's.
- **Sync automatically** (off to start with) starts a sync when you connect the player while the app is open. It only adds songs and updates copies the app made itself. It never replaces or removes anything else, and tells you if it left a song alone. Turning it on doesn't start a sync; the next connection does.
- **Bring music in from this player** (off to start with) adds a **Find New Music** button. It lists songs on the player that aren't in your library, matched by title, artist and length. Tick the albums you want and click **Bring In**. They're copied into your library as Artist, Album, `01 Title`, or next to the album's other songs if it already has a folder, and each copy is checked. A song that's on the player twice comes in once. Nothing on the player changes and nothing in your library is replaced. Then open **Music health** and click **Needs work** to optimize them. **Undo** doesn't remove music you brought in; delete it in Finder if you change your mind.

With **Choose**, tick what should sync in **DAP music**. Artists and albums that are already on your DAP with all their songs are ticked by themselves. To take one off, turn on **Remove what I no longer sync** first, and then untick it. If it stays ticked, a playlist needs it or DAPtimizer didn't copy it. **Check All** and **Uncheck All** apply to what the list is showing, so you can search or pick **Not on your DAP** first and change only those. Above the list you see how many songs and how much space your choice takes, about how much still has to be copied, and what's free on the card. Covers aren't counted.

If the player or the drive your library is on is disconnected during a sync, connect it again and click **Resume**, there or in **Sync DAP**. It copies what's left without asking again, unless it would now replace or remove something you hadn't agreed to. Then you see the preview first. **Forget This Player** deletes what the app remembers about a player.

## Windows and Linux

These versions have the same pages, players and styles. Neither has been tried on a real Windows or Linux computer yet, so test them with a copy of some music first.

- **Windows** (64-bit): unzip `DAPtimizer for Windows.zip` and open `DAPtimizer.exe`. Windows may warn that it doesn't know the app. `Check this PC.bat` tests the engine with made-up songs.
- **Linux** (64-bit Intel or AMD): unpack `DAPtimizer for Linux.tar.gz` and start with `Read me first.txt`. You need to install ffmpeg yourself.

## For changes later

`daptimizer.py` does the covers, tags and volume, `playlists.py` does the playlists, `sync.py` copies to the card, `fit.py` makes each copy suit its DAP, `organize.py` brings music together, `firmware.py` gets firmware ready and copies it, `players.json` holds the player settings, and `app/build.sh` rebuilds the Mac app. `desktop/` holds the Windows and Linux app, and `desktop/build.sh` builds both. `tests/checks.py` and `tests/app_checks.sh` check the engine and the playlist code with made-up songs and simulated cards; run them after a change (they need `brew install ffmpeg`). `app/Third-party software.txt` lists the programs built in and what their licenses ask if you share the app.
