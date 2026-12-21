<#
.SYNOPSIS
    Tests the version detection, song names, grouping and the MusicBrainz filter with made-up titles.

.DESCRIPTION
    Not part of the release. Loads the C# engine from src\Extended-Mix-Finder.ps1 (the $script:EngineSource
    text, without starting the window) and checks it against sample titles. Exit code 0 when all pass.

.EXAMPLE
    powershell -NoProfile -File .\tools\Test-Detection.ps1

.NOTES
    Copyright (c) 2026 Jason Rhodes - MIT licence (see LICENSE)
#>

#Requires -Version 5.1
[Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSAvoidUsingWriteHost', '', Justification = 'A console test: coloured pass and fail lines')]
[CmdletBinding()]
param()

$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent (Split-Path -Parent $MyInvocation.MyCommand.Path)
$scriptPath = Join-Path $root 'src\Extended-Mix-Finder.ps1'
$ast = [Management.Automation.Language.Parser]::ParseFile($scriptPath, [ref]$null, [ref]$null)
$assign = $ast.Find({ param($a) $a -is [Management.Automation.Language.AssignmentStatementAst] -and $a.Left.Extent.Text -eq '$script:EngineSource' }, $true)
if (-not $assign) { throw 'No $script:EngineSource in the script.' }
$source = $assign.Right.Expression.Value
if (-not ('ExtMix.Library' -as [type])) { Add-Type -TypeDefinition $source -ReferencedAssemblies System.Web.Extensions }

$script:Fails = 0; $script:Passes = 0
function Test-That([string]$What, $Got, $Want) {
    if ("$Got" -ceq "$Want") { $script:Passes++ }
    else { $script:Fails++; Write-Host "FAIL  $What`n      got:  $Got`n      want: $Want" -ForegroundColor Red }
}

# --- Which version a title names (title, file name, album -> kind) ---
$kinds = @(
    @('Relax (12" Mix)', '', '', '12inch'),
    @("Relax (12'' Version)", '', '', '12inch'),
    @('Relax (12 Inch Version)', '', '', '12inch'),
    @('Smalltown Boy - 12-inch Version', '', '', '12inch'),
    @('Blue Monday [12in]', '', '', '12inch'),
    @('Tainted Love (Twelve Inch Mix)', '', '', '12inch'),
    @('Song (Extended Version)', '', '', 'extended'),
    @('Song - Extended Mix', '', '', 'extended'),
    @('Song (Ext. Mix)', '', '', 'extended'),
    @('Song (Long Version)', '', '', 'extended'),
    @('Song (Disco Mix)', '', '', 'extended'),
    @('Song (Maxi Version)', '', '', 'maxi'),
    @('Song (Club Mix)', '', '', 'club'),
    @('Song (Dance Mix)', '', '', 'club'),
    @('Song (Shep Pettibone Mix)', '', '', 'remix'),
    @('Song (Remix)', '', '', 'remix'),
    @('Song [Night Owl Re-Edit]', '', '', 'remix'),
    @('Song (Megamix)', '', '', 'remix'),
    @('Song (Dub)', '', '', 'dub'),
    @('Song (Club Dub)', '', '', 'dub'),
    @('Song (Instrumental)', '', '', 'instrumental'),
    @('Song (Radio Edit)', '', '', 'radio'),
    @('Song (7" Version)', '', '', 'radio'),
    @('Song (7 Inch Mix)', '', '', 'radio'),
    @('Song (Single Version)', '', '', 'radio'),
    @('Song (Edit)', '', '', 'radio'),
    @('Song (Remastered 2011)', '', '', 'standard'),
    @('Song (Live at Wembley 1985)', '', '', 'standard'),
    @('Song (Original Mix)', '', '', 'standard'),
    @('Song', '', '', 'standard'),
    # Song names that hold version words are not versions.
    @('Club Tropicana', '', '', 'standard'),
    @('Radio Ga Ga', '', '', 'standard'),
    @('Dub Be Good to Me', '', '', 'standard'),
    @('Mixed Emotions', '', '', 'standard'),
    @('Song (Live 2012 in Paris)', '', '', 'standard'),
    # The file name and the album help when the title says nothing.
    @('Song', 'C:\M\Artist - Song (12" Version).mp3', '', '12inch'),
    @('Song', 'C:\M\Song.mp3', "The 12'' Mixes", '12inch'),
    @('Song', 'C:\M\Song.mp3', 'Greatest Hits (Extended Edition)', 'standard'),
    @('Song', 'C:\M\Song.mp3', 'The Extended Versions', 'extended'),
    @('Song', 'C:\M\Song.mp3', 'Song (Maxi-Single)', 'maxi')
)
foreach ($k in $kinds) {
    Test-That "Kind of '$($k[0])' / '$($k[1])' / '$($k[2])'" ([ExtMix.Detect]::Kind($k[0], $k[1], $k[2])[0]) $k[3]
}

# --- Song names and keys ---
$names = @(
    @('Relax (New York Mix)', 'Relax'),
    @("Relax - 12'' Version", 'Relax'),
    @('Song - 2011 Remaster', 'Song'),
    @('Song (feat. Someone) [Extended Mix]', 'Song'),
    @('Song feat. Someone', 'Song'),
    @('Part One - Part Two', 'Part One - Part Two'),
    @('(Remix)', '(Remix)')
)
foreach ($n in $names) { Test-That "CleanTitle '$($n[0])'" ([ExtMix.Detect]::CleanTitle($n[0])) $n[1] }
Test-That 'Same song key for different versions' ([ExtMix.Detect]::SongKey('Frankie Goes To Hollywood', 'Relax (New York Mix)')) ([ExtMix.Detect]::SongKey('frankie goes to hollywood', "Relax - 12'' Version"))
Test-That 'Leading The and & ignored' ([ExtMix.Detect]::SongKey('The Pet Shop Boys & Friends', 'Héart')) ([ExtMix.Detect]::SongKey('Pet Shop Boys and Friends', 'Heart'))
Test-That 'feat. guest ignored in artist' ([ExtMix.Detect]::ArtistKey('Singer feat. Rapper')) 'singer'
Test-That 'Apostrophes dropped' ([ExtMix.Detect]::TitleKey("Don't You (Forget About Me)")) 'dont you'
$g = [ExtMix.Detect]::FromFileName('C:\Music\03 - Synth Band - Neon Night (12" Mix).mp3')
Test-That 'Artist and title from a file name' ($g -join ' | ') 'Synth Band | Neon Night (12" Mix)'
$g = [ExtMix.Detect]::FromFileName('C:\Music\Synth Band\Night Album\05 Neon Night.flac')
Test-That 'Artist from Artist\Album\ folders' ($g -join ' | ') 'Synth Band | Neon Night'
Test-That 'A number that is part of the name stays' ([ExtMix.Detect]::FromFileName('C:\M\10cc - Rubber Duck.mp3') -join ' | ') '10cc | Rubber Duck'

# --- Grouping, the Longer hint and the tabs ---
function New-T([string]$Artist, [string]$Title, [double]$Seconds, [string]$Album = '') {
    $t = New-Object ExtMix.Track
    $t.Path = "C:\Music\$Artist - $Title $Seconds.mp3" -replace '[<>:"|?*]', '_' -replace '^C_', 'C:'
    $t.Artist = $Artist; $t.Title = $Title; $t.Seconds = $Seconds; $t.Album = $Album; $t.FromTags = $true
    $t.Work()
    return $t
}
$tracks = @(
    (New-T 'Neon Harbour' 'Glass City (Radio Edit)' 215),
    (New-T 'Neon Harbour' 'Glass City (12" Mix)' 420),
    (New-T 'Neon Harbour' 'Glass City' 240),
    (New-T 'Velvet Static' 'Paper Moons' 230),
    (New-T 'Velvet Static' 'Paper Moons' 410 'Velvet Static Hits'),
    (New-T 'Sun Parade' 'Morning Tide (Single Version)' 198),
    (New-T 'Sun Parade' 'Morning Tide' 204),
    (New-T 'Kite Theory' 'Wire Garden (Dub)' 380),
    (New-T 'Kite Theory' 'Wire Garden (Club Mix)' 395)
)
$lib = New-Object ExtMix.Library
$lib.SetTracks([ExtMix.Track[]]$tracks)
$lib.Analyse([string[]]@())
Test-That 'Four songs' $lib.Groups.Count 4
Test-That 'Much longer copy marked Longer' $tracks[4].Kind 'longer'
Test-That 'Album version not Longer than a radio edit by little' $tracks[2].Kind 'standard'
Test-That 'Extended tab: the Longer one' (($lib.Filter('extended', '', [string[]]@(), $false) | ForEach-Object Display) -join ',') 'Paper Moons'
Test-That '12-inch tab' (($lib.Filter('12inch', '', [string[]]@(), $false) | ForEach-Object Display) -join ',') 'Glass City (12" Mix)'
Test-That 'Remix tab has the club mix' (($lib.Filter('remix', '', [string[]]@(), $false) | ForEach-Object Display) -join ',') 'Wire Garden (Club Mix)'
Test-That 'Dub tab' (($lib.Filter('dub', '', [string[]]@(), $false) | ForEach-Object Display) -join ',') 'Wire Garden (Dub)'
Test-That 'Radio edit only: just Sun Parade' (($lib.Filter('radio', '', [string[]]@(), $false) | ForEach-Object Artist | Select-Object -Unique) -join ',') 'Sun Parade'
Test-That 'Radio edit only, strict' (($lib.Filter('radio', '', [string[]]@(), $true) | ForEach-Object Artist | Select-Object -Unique) -join ',') 'Sun Parade'
$sunKey = $tracks[5].SongKey
Test-That 'Radio edit only hides an ignored song' $lib.Filter('radio', '', [string[]]@($sunKey), $false).Count 0
Test-That 'Search: every word must match' (($lib.Filter('all', 'glass 12', [string[]]@(), $false) | ForEach-Object Display) -join ',') 'Glass City (12" Mix)'
Test-That 'Count matches Filter' $lib.Count('all', 'moons', [string[]]@(), $false) 2
Test-That 'Versions longest first' (($lib.Versions($tracks[0].SongKey) | ForEach-Object Seconds) -join ',') '420,240,215'
$lib.Analyse([string[]]@($tracks[1].Path))
Test-That 'Not a match: counts as standard' $tracks[1].Kind 'standard'
Test-That 'Not a match: Glass City now radio edit only' (@($lib.Filter('radio', '', [string[]]@(), $false) | Where-Object Artist -eq 'Neon Harbour').Count) 3

# --- MusicBrainz: reading an answer and picking the longer versions ---
$json = @'
{"created":"2026-12-21T10:00:00Z","count":5,"offset":0,"recordings":[
 {"id":"a1","score":100,"title":"Morning Tide","length":204000,"artist-credit":[{"name":"Sun Parade"}],"releases":[{"title":"Tide Album","date":"1986-05-01"}]},
 {"id":"a2","score":100,"title":"Morning Tide","disambiguation":"extended version","length":389000,"artist-credit":[{"name":"Sun Parade"}],"releases":[{"title":"Morning Tide","date":"1986-04-01"},{"title":"Best Of","date":"1999"}]},
 {"id":"a3","score":98,"title":"Morning Tide (12\" Mix)","length":412500,"artist-credit":[{"name":"Sun Parade"}],"releases":[{"title":"Morning Tide","date":"1986"}]},
 {"id":"a4","score":97,"title":"Morning Tide (12\" Mix)","length":413000,"artist-credit":[{"name":"Sun Parade"}],"releases":[{"title":"12\" Collection","date":"2003"}]},
 {"id":"a5","score":90,"title":"Morning Tide","length":500000,"artist-credit":[{"name":"Other Band"}]},
 {"id":"a6","score":88,"title":"Morning Tide (Maxi Version)","artist-credit":[{"name":"Sun Parade"}]}
]}
'@
$recs = [ExtMix.MusicBrainz]::Parse($json)
Test-That 'Parse: six recordings' $recs.Count 6
Test-That 'Parse: length in seconds' $recs[1].Seconds 389
Test-That 'Parse: earliest release and year' "$($recs[1].Release) ($($recs[1].YearNum))" 'Morning Tide (1986)'
Test-That 'Parse: kind from the disambiguation' $recs[1].Kind 'extended'
$longer = [ExtMix.MusicBrainz]::Longer($recs, 'Sun Parade', 'Morning Tide', 204)
Test-That 'Longer: 12" (once), extended, maxi with no length; not the other band or the same length' (($longer | ForEach-Object Id) -join ',') 'a3,a2,a6'
Test-That 'Search address' ([ExtMix.MusicBrainz]::SearchUrl('Sun Parade', 'Morning Tide')) 'https://musicbrainz.org/ws/2/recording/?query=recording%3A%22Morning%20Tide%22%20AND%20artist%3A%22Sun%20Parade%22&fmt=json&limit=100'

# --- The web page export ---
$nasty = New-T 'Tom & <Jerry>' 'Cat "Chase" <script>alert(1)</script> (Extended Mix)' 400 'A & B'
$rows = [ExtMix.Track[]](@($tracks) + $nasty)
$html = [ExtMix.HtmlReport]::Build($rows, 'Mix <Finder>', 'Everything & more', '21 December 2026', 2, 'Made with test')
Test-That 'HTML: a whole page' ($html.StartsWith('<!DOCTYPE html>') -and $html.TrimEnd().EndsWith('</html>')) 'True'
Test-That 'HTML: no raw tags from the music' ($html.Contains('<script>alert') -or $html.Contains('<Jerry>')) 'False'
Test-That 'HTML: names escaped' ($html.Contains('Tom &amp; &lt;Jerry&gt;') -and $html.Contains('&lt;script&gt;alert(1)&lt;/script&gt;') -and $html.Contains('A &amp; B')) 'True'
Test-That 'HTML: heading and subtitle escaped' ($html.Contains('<h1>Mix &lt;Finder&gt;</h1>') -and $html.Contains('Everything &amp; more')) 'True'
Test-That 'HTML: counts line' ($html.Contains('<b>10</b> files &middot; <b>5</b> songs &middot; from <b>2</b> music folders')) 'True'
Test-That 'HTML: one group per song' ([regex]::Matches($html, '<tr class="g">').Count) 5
Test-That 'HTML: one row per file' ([regex]::Matches($html, '<tr><td>').Count) 10
$counts = ([ExtMix.HtmlReport]::Counts($rows) | ForEach-Object { "$($_.Key)=$($_.Value)" }) -join ','
Test-That 'HTML: counts of each version' $counts (($rows | Group-Object Kind | Sort-Object { [ExtMix.Kinds]::Order($_.Name) } | ForEach-Object { "$($_.Name)=$($_.Count)" }) -join ',')
$gs = [ExtMix.HtmlReport]::Groups($rows); $glassKinds = ''
for ($n = 0; $n -lt $gs.Count; $n++) { if ($gs[$n][0].Artist -eq 'Neon Harbour') { $glassKinds = ($gs[$n] | ForEach-Object { $_.VersionOrder }) -join ',' } }
Test-That 'HTML: a group''s versions in the usual order (long kinds first)' $glassKinds (($glassKinds -split ',' | Sort-Object { [int]$_ }) -join ',')
Test-That 'HTML: all three Glass City files in one group' ($glassKinds -split ',').Count 3
Test-That 'HTML: groups A to Z' (([ExtMix.HtmlReport]::Groups($rows) | ForEach-Object { $_[0].SongName }) -join '|') 'Cat "Chase" <script>alert </script>|Glass City|Morning Tide|Paper Moons|Wire Garden'
Test-That 'HTML: no folder paths' ($html.Contains('C:\Music')) 'False'
Test-That 'HTML: nothing from the internet' ($html -match '(src|href)\s*=\s*"https?:') 'False'

# --- The cache: save and load again ---
$tmp = Join-Path ([IO.Path]::GetTempPath()) ("emf-cache-test-{0}.txt" -f [Guid]::NewGuid().ToString('N'))
[ExtMix.Cache]::Save($tmp, [ExtMix.Track[]]$tracks)
$back = [ExtMix.Cache]::Load($tmp)
Remove-Item -LiteralPath $tmp -Force
Test-That 'Cache: all back' $back.Count $tracks.Count
$one = $back[$tracks[1].Path]
Test-That 'Cache: title, length and kind' "$($one.Title) $($one.Seconds) $($one.DetectedKind)" 'Glass City (12" Mix) 420 12inch'
Test-That 'Cache: Under a folder' ([ExtMix.Cache]::Under('C:\Music\a.mp3', [string[]]@('C:\Music'))) 'True'
Test-That 'Cache: not under a folder with a longer name' ([ExtMix.Cache]::Under('C:\Music2\a.mp3', [string[]]@('C:\Music'))) 'False'
Test-That 'Cache: a whole drive' ([ExtMix.Cache]::Under('M:\a.mp3', [string[]]@('M:\'))) 'True'

Write-Host ''
if ($script:Fails) { Write-Host "$script:Fails failed, $script:Passes passed." -ForegroundColor Red; exit 1 }
Write-Host "All $script:Passes tests passed." -ForegroundColor Green
exit 0
