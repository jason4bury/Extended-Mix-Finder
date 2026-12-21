<p align="center">
  <img src="assets/Extended-Mix-Finder.png" alt="Extended & 12-inch Mix Finder icon" width="128">
</p>

# Extended & 12-inch Mix Finder

Find the extended, 12-inch and remix versions in your music, and the ones you're missing.

![Version](https://img.shields.io/badge/version-v1.00-blue) ![Platform](https://img.shields.io/badge/platform-Windows-0078D6) ![PowerShell](https://img.shields.io/badge/PowerShell-5.1-5391FE) ![Licence](https://img.shields.io/badge/licence-MIT-green) ![Last commit](https://img.shields.io/github/last-commit/jason4bury/Extended-Mix-Finder)

## ✨ Features

Extended & 12-inch Mix Finder is a PowerShell/WPF app for Windows. Point it at your music folders and it works out which version every file is (extended, 12-inch, maxi, club mix, remix, dub, instrumental or radio edit), puts every version of the same song together, and shows you the songs you only have a short version of. It can then ask MusicBrainz which longer versions were released. Your music files are only read, never changed.

- **Scan my music**: reads the title, artist, album, year and length of every MP3, FLAC, M4A, WAV and OGG file in the folders you pick (and the folders inside them), in the background. What was read is kept, so the next scan only reads new and changed files.
- **Knows the versions**: looks for version words in the title's brackets, after " - ", in the file name and in the album name: `12"`, `12''`, `12 inch`, `Extended Mix`, `Maxi Version`, `Club Mix`, `(Shep Pettibone Mix)`, `Dub`, `Instrumental`, `Radio Edit`, `7"`, `Single Version` and more. Song names such as "Club Tropicana" or "Radio Ga Ga" aren't mistaken for versions. A copy much longer than your shortest copy of a song is marked **Longer**.
- **Every version together**: brackets, "feat." guests, remaster notes and accents are left out when matching, so "Relax (New York Mix)" and "Relax - 12'' Version" are the same song. Files with no tags use their "Artist - Title" file names.
- **Tabs**: All, Extended, 12-inch, Remix, Dub & Instrumental, and **Radio edit only**: the songs that have no long version in your music. Each tab shows its count; search (with Clear) and sort by any column. Versions are coloured pills; point at one to see why.
- **Details**: every version you have of the chosen song, longest first, with album, year and length.
- **Play** in your usual player, **Open folder** with the file picked out, **Copy name**, and **Not a match** for a wrong guess (remembered; Settings puts it back).
- **Check online** (optional, free): asks [MusicBrainz](https://musicbrainz.org) which recordings of the song exist and lists the ones longer than yours, with the release and year. Check one song, or every song on Radio edit only (one a second, as MusicBrainz asks). Results are kept and shown in the Online column. Nothing is sent unless you click it, and only the song name and artist.
- **Export** a tab or everything as a **spreadsheet (CSV)** or a **web page (HTML)**. The web page is a single file with every version grouped under its song, coloured version labels, counts of each kind, its own search box, sortable columns and a highlight on the row you click. It prints neatly, follows light or dark, and leaves out folder paths so it's safe to share.
- **Light, dark or the same as Windows**, slim scroll bars, Help (F1) and About. It remembers the window's size and place.

## 🖼️ Screenshots

![Extended & 12-inch Mix Finder showing all versions](docs/screenshots/main-window.png)

![Radio edit only, dark, with longer versions found online](docs/screenshots/radio-edit-only-dark.png)

*The artists, songs and albums in the screenshots are made up (the online results too).*

## 📋 Requirements

- Windows 10 or 11.
- Windows PowerShell 5.1 (built into Windows) with .NET Framework 4.7.2 or later.
- Tags are read by Windows itself: MP3, M4A, WAV, and FLAC on Windows 10 or later. OGG files are read by the app.
- Check online needs an internet connection; everything else works offline.

## 📦 Installation

1. Download `Extended-Mix-Finder-v1.00.zip` from the [latest release](../../releases/latest) and unzip it wherever you like to keep it.
2. Double-click **Extended & 12-inch Mix Finder.cmd** in the unzipped folder. It makes an **Extended & 12-inch Mix Finder** shortcut there and in the Start menu, and starts the tool. From then on, use the shortcut, the Start menu or a pinned taskbar button.

Nothing is installed and no Windows settings are changed. The shortcut runs the script with PowerShell's execution policy bypassed for that run only.

**From the repo:** clone it and double-click **Start Extended & 12-inch Mix Finder.cmd**.

### Why no exe

Home tools used to ship as PS2EXE exes, and antivirus programs (ESET among them) kept flagging those exes as generic trojans by mistake. A plain script and a shortcut give the same one-click start without the false alarms, and you can read exactly what runs.

### Build a release

Double-click **Build.cmd** in the repo folder. It reads `build.json`, checks every script for syntax errors and that `$script:AppVersion` matches the newest `CHANGELOG.md` entry, runs PSScriptAnalyzer if it's installed, copies the release files into `..\Builds\Extended & 12-inch Mix Finder v<version>\`, zips that folder as `..\Builds\Extended-Mix-Finder-v<version>.zip` for the GitHub release (build.json's `Slug` names the zip), refreshes `..\Builds\Extended & 12-inch Mix Finder.lnk` (what the Home Launcher starts) and scans the result with ESET's command-line scanner if it's installed.

`tools\Make-Icon.ps1` draws the icon in the app's colour, `tools\Test-Detection.ps1` tests the version detection, grouping and MusicBrainz filter with sample titles, `tools\New-TestData.ps1` makes made-up test music (needs FFmpeg) and `tools\Test-Start.ps1` is the start test (see the notes at its top); none of them is part of the release.

## 🚀 Usage

1. Start Extended & 12-inch Mix Finder (the shortcut, the Start menu, or **Extended & 12-inch Mix Finder.cmd**).
2. Click **Music folders...**, then **Add folder...** for each folder your music is in.
3. Click **Scan my music**. A big collection takes a while the first time; later scans are quick.
4. Click the tabs: **Extended**, **12-inch**, **Remix**, **Dub & Instrumental** show what you have; **Radio edit only** shows the songs you only have short.
5. Click a song to see every version of it; **Play** or **Open folder**.
6. On **Radio edit only**, click **Check all online** (or **Check online** for one song) to see the longer versions that were released. **Export...** makes a shopping list, as a spreadsheet or a web page.

## ⚙️ Configuration

**Settings** has the look (Light, Dark or the same as Windows), the files you marked Not a match and the songs hidden from Radio edit only (with **Put back**), **Forget the online results** and **Forget what was read** (the next scan reads every file again). Settings stays open after Save. Music folders are set with **Music folders...**.

It starts blank: no music folder until you pick one.

**Where settings live:** your settings and online results are in `%APPDATA%\Extended & 12-inch Mix Finder\` (`settings.json`, `online.json`). What was read from your music is a cache in `%LOCALAPPDATA%\Extended & 12-inch Mix Finder\` (`music-cache.txt`), made again if you delete it. They stay on your PC and are never inside the repo or the `Builds\` folder, so rebuilding or updating can't touch them.

## 📝 Changelog

See [CHANGELOG.md](CHANGELOG.md).

## 📄 Licence

[MIT](LICENSE). Copyright (c) 2026 Jason Rhodes.

Online results come from [MusicBrainz](https://musicbrainz.org), whose data is free to use (CC0).

Created by Jason Rhodes, built with Claude (Anthropic).
