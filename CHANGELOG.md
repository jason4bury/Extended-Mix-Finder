# Changelog

All notable changes to this project are documented here. The format follows
[Keep a Changelog](https://keepachangelog.com/en/1.1.0/), with versions numbered
`<major>.<minor>` and a two-digit minor (v1.00, v1.01 ... v1.10) to match the release folder names.

## [Unreleased]

## [1.03] - 2026-12-27

### Changed
- **Help** has a new look, like Download Queue Board's: buttons along the top for each topic (Getting started, How versions are found, The list, Check online and More), a big title for the page, headings in the app's colour, and lists with bullets and numbers so the steps are easier to follow. The wording is the same, just grouped into pages.

## [1.02] - 2026-12-26
### Changed
- Tidier code behind the scenes: each place where the app quietly steps past a small problem (such as a picture or setting it can't read) now says why. Nothing changes in how the app works.
- Easier-to-see scrollbars in the light look: the scrollbar handle is now a darker shade, so it stands out from the window behind it. The dark look is unchanged.

## [1.01] - 2026-12-25

### Changed
- **Help** now names every button: Check online for longer versions (right-click menu) and the four Export... choices (this tab or everything, as a spreadsheet CSV or a web page HTML).

## [1.00] - 2026-12-21
First release.

### Added
- Music folders (Add folder with Windows' own folder picker, Remove folder, Open) and Scan my music: reads the title, artist, album, year and length of every MP3, FLAC, M4A, WAV and OGG file with Windows' own tag reader (OGG with its own reader), in the background with a progress bar and Cancel. What was read is cached, so later scans only read new and changed files; what was found last time shows at start.
- Version detection from the words in the title's brackets, after " - " in the title, in the file name's brackets and in the album name: Extended, 12-inch, Maxi, Club mix, Remix (named mixes and edits), Dub, Instrumental, Radio edit (radio edit, 7-inch, single version) and Standard. Song names such as "Club Tropicana" or "Radio Ga Ga" are not taken for versions. A copy much longer than the shortest copy of the same song is marked Longer.
- Every version of the same song by the same artist grouped together (brackets, "feat." guests, remaster notes, accents, "&"/"and" and a leading "The" ignored). Files with no tags use "Artist - Title" file names or Artist\Album\ folders.
- Tabs: All, Extended, 12-inch, Remix, Dub & Instrumental and Radio edit only (songs with no long version in your music, with an option for songs that have a radio edit, 7-inch or single version), each with its count. Search box with Clear (Esc). Sortable columns: Song, Artist, Year, Version (coloured pill with a tooltip saying why), Length, Album, Online, File.
- Details pane: every version you have of the chosen song, longest first; double-click to play.
- Play (your usual player, Enter or double-click), Open folder (file picked out in File Explorer), and a right-click menu with Copy name, Check online and Not a match (a file counts as an ordinary version; on Radio edit only, the song is hidden), remembered, with Put back in Settings.
- Check online: asks MusicBrainz (free, no account) for recordings of the song and lists those at least 20 seconds longer than your longest copy, or named as a long version, with the release and year; one song, or every song on Radio edit only (one request a second, with a time estimate and Cancel). Results are kept for next time and shown in the Online column; Look on MusicBrainz opens the same search in the browser.
- Export... this tab or everything found, as a spreadsheet (CSV) or as a web page (HTML) with songs grouped, version labels, counts, search, sorting and click-to-highlight rows.
- Turquoise colour (#1AA39A), Light / Dark / Follow Windows look, slim scroll bars, a solid multi-size taskbar icon (a 12-inch record), "Extended & 12-inch Mix Finder v1.00" in the title bar, the app's own message boxes, Help (F1), About, Settings that stay open after Save, and a window that remembers its size and place.
- Settings and online results in %APPDATA%\Extended & 12-inch Mix Finder; the scan cache in %LOCALAPPDATA%\Extended & 12-inch Mix Finder. Starts blank: no music folder until you pick one.
