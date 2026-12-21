<#
.SYNOPSIS
    Makes made-up test music for Extended & 12-inch Mix Finder (not part of the release).

.DESCRIPTION
    Uses FFmpeg to write short, quiet, low-quality files with made-up artists, titles and albums in
    <Root>\Music (MP3, FLAC, M4A, WAV and OGG, one with no tags), and <Root>\Data\settings.json pointing
    at that folder, for the start test:
        .\tools\New-TestData.ps1 -Root "$env:TEMP\EmfTest"
        $env:EMF_DATA_DIR = "$env:TEMP\EmfTest\Data"; $env:EMF_SELFTEST = (Resolve-Path .\tools\Test-Start.ps1)
        powershell -NoProfile -STA -File .\src\Extended-Mix-Finder.ps1

.NOTES
    Copyright (c) 2026 Jason Rhodes - MIT licence (see LICENSE)
#>

#Requires -Version 5.1
[CmdletBinding()]
param([Parameter(Mandatory)][string]$Root)

$ErrorActionPreference = 'Stop'
$ffmpeg = (Get-Command ffmpeg -ErrorAction SilentlyContinue).Source
if (-not $ffmpeg) { throw 'FFmpeg is needed to make the test files (winget install Gyan.FFmpeg).' }
if (Test-Path -LiteralPath $Root) { Remove-Item -LiteralPath $Root -Recurse -Force }
$music = Join-Path $Root 'Music'
$data = Join-Path $Root 'Data'
New-Item -ItemType Directory -Path $music, $data -Force | Out-Null

# Artist, album, year, title, seconds, extension. All made up.
$songs = @(
    @('Neon Harbour', 'Glass City', 1984, 'Glass City (Radio Edit)', 215, 'mp3'),
    @('Neon Harbour', 'Glass City', 1984, 'Glass City (12" Mix)', 421, 'mp3'),
    @('Neon Harbour', 'Harbour Lights', 1985, 'Glass City', 240, 'flac'),
    @('Velvet Static', 'Paper Moons', 1986, 'Paper Moons', 228, 'm4a'),
    @('Velvet Static', 'Static Hits', 1990, 'Paper Moons', 409, 'mp3'),
    @('Velvet Static', 'Paper Moons', 1986, 'Paper Moons (Extended Version)', 395, 'mp3'),
    @('Sun Parade', 'Morning Tide', 1987, 'Morning Tide (Single Version)', 198, 'mp3'),
    @('Sun Parade', 'Morning Tide', 1987, 'Morning Tide', 204, 'ogg'),
    @('Kite Theory', 'Wire Garden', 1991, 'Wire Garden (Dub)', 380, 'mp3'),
    @('Kite Theory', 'Wire Garden', 1991, 'Wire Garden (Club Mix)', 395, 'wav'),
    @('Kite Theory', 'Wire Garden', 1991, 'Wire Garden (Instrumental)', 230, 'mp3'),
    @('Coral Avenue', 'Club Lagoon', 1983, 'Club Lagoon', 212, 'mp3'),
    @('Coral Avenue', 'Club Lagoon', 1983, 'Club Lagoon (Maxi Version)', 352, 'mp3'),
    @('Coral Avenue', "The 12'' Mixes", 1989, 'Radio Waves', 370, 'mp3'),
    @('Coral Avenue', 'Club Lagoon', 1983, 'Radio Waves (Night Drive Remix)', 300, 'mp3'),
    @('Silver Pylon', 'Echo Rooms', 1988, 'Echo Rooms (7" Version)', 190, 'mp3'),
    @('Silver Pylon', 'Echo Rooms', 1988, 'Holding Pattern', 236, 'mp3')
)
$n = 0
foreach ($s in $songs) {
    $n++
    $dir = Join-Path $music (Join-Path $s[0] $s[1])
    New-Item -ItemType Directory -Path $dir -Force | Out-Null
    $file = Join-Path $dir (('{0:00} - {1}.{2}' -f $n, ($s[3] -replace '"', "''"), $s[5]))
    $codec = switch ($s[5]) { 'mp3' { @('-c:a', 'libmp3lame', '-b:a', '32k', '-ar', '44100') } 'flac' { @('-c:a', 'flac') } 'm4a' { @('-c:a', 'aac', '-b:a', '16k') } 'wav' { @('-c:a', 'pcm_u8') } 'ogg' { @('-c:a', 'libvorbis', '-q:a', '0') } }
    # Windows PowerShell 5.1 drops bare quotes from native arguments; PowerShell 7.3+ passes them as they are.
    $title = if ($PSVersionTable.PSVersion -lt [version]'7.3') { "title=$($s[3])" -replace '"', '\"' } else { "title=$($s[3])" }
    $meta = @('-metadata', $title, '-metadata', "artist=$($s[0])", '-metadata', "album=$($s[1])", '-metadata', "date=$($s[2])")
    if ($s[5] -eq 'mp3') { $meta += @('-id3v2_version', '3') }
    $ffArgs = @('-hide_banner', '-loglevel', 'error', '-y', '-f', 'lavfi', '-i', "sine=frequency=220:duration=$($s[4]):sample_rate=44100", '-af', 'volume=0.05', '-ac', '1') + $codec + $meta + @($file)
    & $ffmpeg @ffArgs
    if ($LASTEXITCODE) { throw "FFmpeg failed on $file" }
}
# One file with no tags: everything comes from its name.
$untagged = Join-Path $music "Glass Choir - Silver Line (12'' Version).mp3"
& $ffmpeg -hide_banner -loglevel error -y -f lavfi -i 'sine=frequency=220:duration=360:sample_rate=44100' -af 'volume=0.05' -ac 1 -c:a libmp3lame -b:a 32k -ar 44100 -map_metadata -1 -write_xing 1 $untagged
if ($LASTEXITCODE) { throw 'FFmpeg failed on the untagged file' }

$settings = [pscustomobject]@{ Look = 'System'; Folders = @($music); IgnoredFiles = @(); IgnoredSongs = @(); StrictRadio = $false; LastTab = 'all'; LastScan = ''; Window = '' }
ConvertTo-Json $settings | Set-Content -LiteralPath (Join-Path $data 'settings.json') -Encoding UTF8
Write-Output "$($songs.Count + 1) made-up music files in $music; settings in $data"
