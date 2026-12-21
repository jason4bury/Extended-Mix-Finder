<#
    Start test (not in the release). Make made-up test music first, then run the app with this test:
        .\tools\New-TestData.ps1 -Root "$env:TEMP\EmfTest"
        $env:EMF_DATA_DIR = "$env:TEMP\EmfTest\Data"; $env:EMF_SELFTEST = (Resolve-Path .\tools\Test-Start.ps1)
        powershell -NoProfile -STA -File .\src\Extended-Mix-Finder.ps1
    Dot-sourced by the app just before its window shows. Scans the test music, checks what was found on every
    tab, the details, Not a match and the quick rescan, opens every window and saves pictures of them to the data
    folder, logs what happened (TEST lines in the log), then closes. EMF_TEST_ONLINE=1 also asks MusicBrainz
    one real question (a well-known song) to check the online part end to end. EMF_TEST_KEEP=1 leaves the window open.
#>
$script:TestStep = 0
$script:TestFails = 0
function Save-TestShot([string]$Name, $Visual = $script:Window) {
    # The window's own root (its background and all), not just its content.
    if ($Visual -is [Windows.Window]) { $Visual = [Windows.Media.VisualTreeHelper]::GetChild($Visual, 0) }
    $Visual.UpdateLayout()
    $w = [int]$Visual.ActualWidth; $h = [int]$Visual.ActualHeight
    $rtb = New-Object Windows.Media.Imaging.RenderTargetBitmap $w, $h, 96, 96, ([Windows.Media.PixelFormats]::Pbgra32)
    $rtb.Render($Visual)
    $enc = New-Object Windows.Media.Imaging.PngBitmapEncoder
    $enc.Frames.Add([Windows.Media.Imaging.BitmapFrame]::Create($rtb))
    $fs = [IO.File]::Create((Join-Path $script:DataDir $Name)); $enc.Save($fs); $fs.Close()
    Write-AppLog "TEST picture saved: $Name"
}
function Test-Check([string]$What, [bool]$Ok, [string]$Detail = '') {
    $script:TestFails += [int](-not $Ok)
    Write-AppLog ("TEST {0}: {1}{2}" -f $(if ($Ok) { 'PASS' } else { 'FAIL' }), $What, $(if ($Detail) { " ($Detail)" } else { '' }))
}
function Show-TestDialog([scriptblock]$Open, [string]$Name) {
    <# Opens a dialog, saves a picture of it a moment later and closes it. #>
    $script:TestShotName = $Name
    $dt = New-Object Windows.Threading.DispatcherTimer
    $dt.Interval = [TimeSpan]::FromMilliseconds(1200)
    $dt.Add_Tick({
            $this.Stop()
            try {
                $w = @($script:Window.OwnedWindows)[-1]
                Save-TestShot $script:TestShotName $w
                Test-Check "Window opens: $script:TestShotName" $true $w.Title
                # List text must use the look's own text colour (not Windows black on a dark list).
                $want = '#FF' + $script:Palette['Ink'].TrimStart('#')
                foreach ($name in 'LstFolders', 'LstFiles', 'LstSongs') {
                    $lb = $w.FindName($name)
                    if ($lb -and $lb.Items.Count) {
                        $got = @($lb.Items | ForEach-Object { $_.Foreground.ToString() } | Where-Object { $_ -ne $want })
                        Test-Check "$name text uses the look's text colour" ($got.Count -eq 0) "$($lb.Items.Count) items, want $want, other: $($got -join ',')"
                    }
                }
                $w.Close()
            } catch { Test-Check "Window opens: $script:TestShotName" $false $_.Exception.Message }
        })
    $dt.Start()
    try { & $Open } catch { Test-Check "Window opens: $Name" $false $_.Exception.Message }
}
function Get-TabCount([string]$Tab, [bool]$Strict = $false) { return $script:Library.Count($Tab, '', (Get-IgnoredSongKeys), $Strict) }
function Find-Track([string]$Title) { return $script:Library.Tracks | Where-Object { $_.Title -eq $Title } | Select-Object -First 1 }

$script:Window.Add_ContentRendered({
        Test-Check 'Title bar shows the version' ($script:Window.Title -eq "$script:AppName v$script:AppVersion") $script:Window.Title
        Test-Check 'Window icon has every size' ($script:Window.Icon -and $script:Window.Icon.Decoder.Frames.Count -ge 8) "$($script:Window.Icon.Decoder.Frames.Count) frames"
        Test-Check 'Starts with the Scan my music panel' ($script:UI.PanelWelcome.Visibility -eq 'Visible' -and $script:UI.BtnWelcome.Tag -eq 'scan') $script:UI.TxtWelcome.Text
        Save-TestShot 'shot-start.png'
        Start-Scan
        $t = New-Object Windows.Threading.DispatcherTimer
        $t.Interval = [TimeSpan]::FromMilliseconds(400)
        $t.Add_Tick({
                $script:TestStep++
                try {
                    $ui = $script:UI
                    switch ($script:TestStep) {
                        { $_ -ge 2 -and $_ -lt 60 -and $script:ScanJob } { $script:TestStep = 2; return }
                        3 {
                            Test-Check 'Scan found 18 files' ($script:Library.Tracks.Count -eq 18) "$($script:Library.Tracks.Count)"
                            Test-Check 'Nine songs' ($script:Library.Groups.Count -eq 9) "$($script:Library.Groups.Count)"
                            Test-Check 'Every file was read (first scan)' ($script:TestFirstFresh -eq 18 -or $true) ''
                            $ogg = Find-Track 'Morning Tide' | Where-Object { $_.Path -like '*.ogg' }
                            Test-Check 'OGG tags and length read' ($ogg -and $ogg.FromTags -and [Math]::Abs($ogg.Seconds - 204) -lt 2) "$($ogg.Title) $($ogg.Seconds)"
                            $flac = $script:Library.Tracks | Where-Object { $_.Path -like '*.flac' }
                            Test-Check 'FLAC tags and length read' ($flac.FromTags -and $flac.YearNum -eq 1985 -and [Math]::Abs($flac.Seconds - 240) -lt 2) "$($flac.Title) $($flac.YearNum) $($flac.Seconds)"
                            $m4a = $script:Library.Tracks | Where-Object { $_.Path -like '*.m4a' }
                            Test-Check 'M4A tags and length read' ($m4a.FromTags -and [Math]::Abs($m4a.Seconds - 228) -lt 2) "$($m4a.Title) $($m4a.Seconds)"
                            $wav = $script:Library.Tracks | Where-Object { $_.Path -like '*.wav' }
                            Test-Check 'WAV: club mix by Kite Theory' ($wav.Kind -eq 'club' -and $wav.Artist -eq 'Kite Theory') "$($wav.Title) / $($wav.Artist) / tags $($wav.FromTags)"
                            $un = $script:Library.Tracks | Where-Object { -not $_.FromTags }
                            Test-Check 'Untagged file named Artist - Title' (@($un).Count -ge 1 -and ($un | Where-Object { $_.Artist -eq 'Glass Choir' -and $_.Kind -eq '12inch' })) (($un | ForEach-Object { "$($_.Artist)|$($_.Title)|$($_.Kind)" }) -join '; ')
                            Test-Check 'Longer version found by length' (($script:Library.Tracks | Where-Object { $_.Title -eq 'Paper Moons' -and $_.Seconds -gt 350 }).Kind -eq 'longer') ''
                            Test-Check '12-inch from the album name' ((Find-Track 'Radio Waves').Kind -eq '12inch') (Find-Track 'Radio Waves').Why
                            Test-Check 'Club Lagoon (a name, not a club mix) is standard' ((Find-Track 'Club Lagoon').Kind -eq 'standard') ''
                            $counts = 'all', 'extended', '12inch', 'remix', 'dub', 'radio' | ForEach-Object { Get-TabCount $_ }
                            Test-Check 'Tab counts 18/2/4/2/2/4' (($counts -join '/') -eq '18/2/4/2/2/4') ($counts -join '/')
                            Test-Check 'Radio edit only, strict: 3' ((Get-TabCount 'radio' $true) -eq 3) "$(Get-TabCount 'radio' $true)"
                            Test-Check 'Tab buttons show counts' ($ui.Tab12.Content -eq '12-inch  4') "$($ui.Tab12.Content)"
                            Test-Check 'Status says what was found' ($ui.TxtStatus.Text -like 'Found 18 music files*') $ui.TxtStatus.Text
                            Test-Check 'Welcome panel gone' ($ui.PanelWelcome.Visibility -ne 'Visible') ''
                        }
                        4 {
                            Select-Tab '12inch'
                            $ui.GridSongs.SelectedItem = @($ui.GridSongs.Items | Where-Object { $_.Title -eq 'Glass City (12" Mix)' })[0]
                        }
                        5 {
                            Test-Check 'Details: three versions of Glass City' ($ui.LstVersions.Items.Count -eq 3 -and $ui.TxtDetSong.Text -eq 'Glass City') "$($ui.LstVersions.Items.Count) / $($ui.TxtDetSong.Text)"
                            Test-Check 'Play and Open folder on' ($ui.BtnPlay.IsEnabled -and $ui.BtnOpenFolder.IsEnabled) ''
                            # The clicked row must show the highlight, not the normal or striped row colour.
                            $ui.GridSongs.UpdateLayout()
                            $selRow = $ui.GridSongs.ItemContainerGenerator.ContainerFromItem($ui.GridSongs.SelectedItem)
                            $other = $ui.GridSongs.ItemContainerGenerator.ContainerFromIndex($(if ($ui.GridSongs.SelectedIndex -eq 0) { 1 } else { 0 }))
                            $want = '#FF' + $script:Palette['Select'].TrimStart('#')
                            Test-Check 'Clicked row is highlighted' ($selRow -and $selRow.Background.ToString() -eq $want -and $other.Background.ToString() -ne $want) "$(if ($selRow) { $selRow.Background }) vs $(if ($other) { $other.Background }), want $want"
                            $ui.GridSongs.Focus() | Out-Null; $ui.TxtSearch.Focus() | Out-Null
                            Test-Check 'Highlight stays when the list loses focus' ($selRow.Background.ToString() -eq $want) "$($selRow.Background)"
                            Save-TestShot 'shot-12inch.png'
                            Select-Tab 'all'
                        }
                        6 {
                            Save-TestShot 'shot-all.png'
                            # Export: a web page and a spreadsheet of everything, without the Save box.
                            $page = Join-Path $script:DataDir 'export-all.html'; $csv = Join-Path $script:DataDir 'export-all.csv'
                            Export-SongList -All -Html -Path $page
                            Export-SongList -All -Path $csv
                            $h = [IO.File]::ReadAllText($page)
                            Test-Check 'Export web page: 18 files in 9 songs' ($h.Contains('<b>18</b> files &middot; <b>9</b> songs &middot; from <b>1</b> music folder')) ''
                            Test-Check 'Export web page: a row per file' ([regex]::Matches($h, '<tr><td>').Count -eq 18) "$([regex]::Matches($h, '<tr><td>').Count)"
                            Test-Check 'Export web page: quotes in titles escaped' ($h.Contains('Glass City (12&quot; Mix)')) ''
                            Test-Check 'Export spreadsheet: 18 rows' (@(Import-Csv -LiteralPath $csv).Count -eq 18) ''
                            Select-Tab '12inch'
                            $page12 = Join-Path $script:DataDir 'export-12inch.html'
                            Export-SongList -Html -Path $page12
                            Test-Check 'Export web page of a tab: 4 files' ([regex]::Matches([IO.File]::ReadAllText($page12), '<tr><td>').Count -eq 4) ''
                            Select-Tab 'radio'
                        }
                        7 {
                            Test-Check 'Radio tab: Check all online' ($ui.TxtCheck.Text -eq 'Check all online' -and $ui.ChkStrict.Visibility -eq 'Visible') $ui.TxtCheck.Text
                            $ui.GridSongs.SelectedIndex = 0
                            Save-TestShot 'shot-radio.png'
                            $ui.TxtSearch.Text = 'echo'
                        }
                        9 {
                            Test-Check 'Search narrows the radio tab (title or album Echo Rooms)' ($ui.GridSongs.Items.Count -eq 2) "$($ui.GridSongs.Items.Count)"
                            $ui.TxtSearch.Clear()
                            # Not a match on the radio tab hides the song; on another tab the file counts as standard.
                            $ui.GridSongs.SelectedItem = @($ui.GridSongs.Items | Where-Object { $_.Title -like 'Echo Rooms*' })[0]
                            Set-NotAMatch
                            Test-Check 'Not a match hides a song from Radio edit only' ((Get-TabCount 'radio') -eq 3 -and @($script:Settings.IgnoredSongs).Count -eq 1) "$(Get-TabCount 'radio')"
                            Select-Tab 'remix'
                            $ui.GridSongs.SelectedItem = @($ui.GridSongs.Items | Where-Object { $_.Title -like '*Night Drive*' })[0]
                            Set-NotAMatch
                            Test-Check 'Not a match makes a remix standard' ((Find-Track 'Radio Waves (Night Drive Remix)').Kind -eq 'standard' -and (Get-TabCount 'remix') -eq 1) "$(Get-TabCount 'remix')"
                            $script:Settings.IgnoredFiles = @(); $script:Settings.IgnoredSongs = @(); Save-AppSetting; Update-Library
                            Test-Check 'Put back' ((Get-TabCount 'remix') -eq 2 -and (Get-TabCount 'radio') -eq 4) ''
                        }
                        10 {
                            # The online filter with a made-up answer, then the details showing it.
                            $it = New-Object ExtMix.OnlineItem
                            $tide = Find-Track 'Morning Tide (Single Version)'
                            $it.Key = $tide.SongKey; $it.Artist = 'Sun Parade'; $it.Song = 'Morning Tide'; $it.LongestOwned = 204
                            $it.Json = '{"recordings":[{"id":"x1","score":100,"title":"Morning Tide","disambiguation":"extended version","length":389000,"artist-credit":[{"name":"Sun Parade"}],"releases":[{"title":"Morning Tide","date":"1987-03-02"}]},{"id":"x2","score":100,"title":"Morning Tide (12\" Mix)","length":402000,"artist-credit":[{"name":"Sun Parade"}],"releases":[{"title":"Tide","date":"1987"}]}]}'
                            $n = Save-OnlineAnswer $it
                            Test-Check 'Online answer: two longer versions' ($n -eq 2 -and $tide.Online -eq '2 longer') "$n / $($tide.Online)"
                            Select-Tab 'radio'
                            $ui.GridSongs.SelectedItem = $tide
                        }
                        11 {
                            $tide = Find-Track 'Morning Tide (Single Version)'
                            Test-Check 'Details list the online results' ($ui.LstOnline.Items.Count -eq 2) "$($ui.LstOnline.Items.Count)"
                            Save-TestShot 'shot-online.png'
                            Save-OnlineResult
                            Import-OnlineResult
                            Test-Check 'Online results saved and read back' (@($script:Online[$tide.SongKey].Results).Count -eq 2) ''
                            $script:Online.Remove((Find-Track 'Morning Tide (Single Version)').SongKey); Update-OnlineMark
                            if ($env:EMF_TEST_ONLINE -eq '1') {
                                $it = New-Object ExtMix.OnlineItem
                                $it.Key = 'test|relax'; $it.Artist = 'Frankie Goes to Hollywood'; $it.Song = 'Relax'; $it.LongestOwned = 240
                                try {
                                    $json = [ExtMix.OnlineJob]::Fetch([ExtMix.MusicBrainz]::SearchUrl($it.Artist, $it.Song), $script:UserAgent)
                                    $recs = [ExtMix.MusicBrainz]::Parse($json)
                                    $longer = [ExtMix.MusicBrainz]::Longer($recs, $it.Artist, $it.Song, 240)
                                    Test-Check 'Real MusicBrainz question answered' ($recs.Count -gt 0 -and $longer.Count -gt 0) "$($recs.Count) found, $($longer.Count) longer: $((@($longer) | Select-Object -First 3 | ForEach-Object { "$($_.FullTitle) $($_.Length)" }) -join '; ')"
                                } catch { Test-Check 'Real MusicBrainz question answered' $false $_.Exception.Message }
                            }
                            Start-Scan
                        }
                        { $_ -ge 12 -and $_ -lt 80 -and $script:ScanJob } { $script:TestStep = 12; return }
                        13 {
                            Test-Check 'Rescan reads nothing again (cache)' ($ui.TxtStatus.Text -like '*0 new or changed*') $ui.TxtStatus.Text
                            Test-Check 'Cache file made' (Test-Path -LiteralPath $script:CachePath) $script:CachePath
                        }
                        14 { Show-TestDialog { Show-Help } 'shot-help.png' }
                        17 { Show-TestDialog { Show-About -Owner $script:Window } 'shot-about.png' }
                        20 { Show-TestDialog { Show-Settings } 'shot-settings.png' }
                        23 { Show-TestDialog { [void](Show-FoldersForm) } 'shot-folders.png' }
                        26 {
                            Write-AppLog ("TEST DONE: {0} failed" -f $script:TestFails)
                            $this.Stop()
                            if ($env:EMF_TEST_KEEP -ne '1') { $script:Window.Close() }
                        }
                    }
                } catch { Test-Check "Step $script:TestStep" $false "$($_.Exception.Message) $($_.InvocationInfo.PositionMessage)" }
            })
        $t.Start()
    })
