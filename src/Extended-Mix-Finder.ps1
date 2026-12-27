<#
.SYNOPSIS
    Extended & 12-inch Mix Finder - Find the extended, 12-inch and remix versions in your music, and the ones you're missing.

.DESCRIPTION
    PowerShell/WPF tool for finding extended, 12-inch and remix versions in your music collection.

    Reads the tags of the music in the folders you pick (MP3, FLAC, M4A, WAV and OGG), works out which
    version each file is (extended, 12-inch, maxi, club mix, remix, dub, instrumental, radio edit ...)
    from its title, file name and album, and groups every version of the same song by the same artist.
    Tabs show each kind; "Radio edit only" shows the songs you only have a short version of, and
    Check online asks MusicBrainz (free, optional) which longer versions were released.

    Project layout (house style):
        <project>\Source\               the git repo (this script is in Source\src\)
        <project>\Source\assets\        icon (.ico) and logo (.png)
        <project>\Builds\               "Extended & 12-inch Mix Finder v<version>\" release folders, their zips and
                                        "Extended & 12-inch Mix Finder.lnk", made by Build.cmd (no exe)
    Settings and data: %APPDATA%\Extended & 12-inch Mix Finder
    What it found in your music (a cache): %LOCALAPPDATA%\Extended & 12-inch Mix Finder

.NOTES
    Author:    Jason Rhodes
    Copyright: (c) 2026 Jason Rhodes - MIT licence (see LICENSE)
    Version:   see $script:AppVersion below and CHANGELOG.md
    Runs in Windows PowerShell 5.1 on an STA thread (WPF needs it).
#>

#Requires -Version 5.1

$ErrorActionPreference = 'Stop'

# The version lives here and in CHANGELOG.md; Build.cmd stops if they disagree.
# Two-digit minor: 1.00, 1.01 ... 1.10. The release folder is "Extended & 12-inch Mix Finder v<version>".
$script:AppName     = 'Extended & 12-inch Mix Finder'
$script:AppVersion  = '1.03'
$script:Description = 'PowerShell/WPF tool for finding extended, 12-inch and remix versions in your music collection'
$script:Copyright   = 'Copyright (c) 2026 Jason Rhodes'
$script:RepoUrl     = 'https://github.com/jason4bury/Extended-Mix-Finder'
$script:IsPrivate   = $false   # private tools keep their data in <project>\Data, inside the vault
$script:AppId       = 'jason4bury.Extended-Mix-Finder'   # taskbar ID; the shortcut made by New-ExtendedMixFinderShortcut.ps1 uses the same one

# The app's one colour, fixed at build time (no colour setting in the app). Change it here only;
# the light and dark shades are worked out from it. tools\Make-Icon.ps1 reads it to draw the icon.
$script:AccentColour = '#1AA39A'   # Turquoise (chosen at build time; no colour setting in the app)
$script:FillColour   = '#127A73'   # a touch deeper, behind white text: 5.3:1, easy to read

# MusicBrainz asks every program to say who it is (https://musicbrainz.org/doc/MusicBrainz_API/Rate_Limiting).
$script:UserAgent = "ExtendedMixFinder/$($script:AppVersion) ( https://github.com/jason4bury/Extended-Mix-Finder )"

# ---------------------------------------------------------------------------
#  Where is everything? No exe: this script runs from Source\src\ (while
#  developing) or from a release folder, Builds\Extended & 12-inch Mix Finder v<version>\ (or
#  wherever the release zip was unpacked), with assets\ beside it.
# ---------------------------------------------------------------------------
# WPF needs an STA thread. Started any other way, restart in Windows PowerShell with -STA.
if ([Threading.Thread]::CurrentThread.GetApartmentState() -ne 'STA') {
    $ps = Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'
    Start-Process -FilePath $ps -ArgumentList @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-STA', '-WindowStyle', 'Hidden', '-File', "`"$PSCommandPath`"")
    return
}

# One taskbar button with the tool's own icon (not PowerShell's), and pinning it pins the tool.
try {
    Add-Type -Namespace 'HomeTool' -Name 'Shell' -MemberDefinition '[DllImport("shell32.dll", CharSet = CharSet.Unicode)] public static extern int SetCurrentProcessExplicitAppUserModelID(string appId);'
    [void][HomeTool.Shell]::SetCurrentProcessExplicitAppUserModelID($script:AppId)
} catch { Write-Verbose "No taskbar ID: $($_.Exception.Message)" }

$script:ProgramDir = Split-Path -Parent $PSCommandPath
$script:AssetsDir  = @((Join-Path $script:ProgramDir 'assets'), (Join-Path (Split-Path -Parent $script:ProgramDir) 'assets')) |
    Where-Object { Test-Path -LiteralPath $_ } | Select-Object -First 1
if (-not $script:AssetsDir) { $script:AssetsDir = Join-Path $script:ProgramDir 'assets' }

function Get-DataDir {
    <# Public tools: %APPDATA%\<App Name>. Never inside Source\ (keeps personal data out of git) or a
       release folder (each version has its own). EMF_DATA_DIR overrides it (for tests). #>
    if ($env:EMF_DATA_DIR) { return $env:EMF_DATA_DIR }
    if (-not $script:IsPrivate) { return (Join-Path $env:APPDATA $script:AppName) }
    $up = Split-Path -Parent $script:ProgramDir
    if (@('Source', 'Builds') -contains (Split-Path -Leaf $up)) { return (Join-Path (Split-Path -Parent $up) 'Data') }
    return (Join-Path $script:ProgramDir 'Data')
}
$script:DataDir      = Get-DataDir
$script:LocalDir     = if ($env:EMF_DATA_DIR) { Join-Path $env:EMF_DATA_DIR 'Local' } else { Join-Path $env:LOCALAPPDATA $script:AppName }
$script:SettingsPath = Join-Path $script:DataDir 'settings.json'
$script:OnlinePath   = Join-Path $script:DataDir 'online.json'
$script:LogPath      = Join-Path $script:DataDir "$($script:AppName).log"
$script:CachePath    = Join-Path $script:LocalDir 'music-cache.txt'
foreach ($d in $script:DataDir, $script:LocalDir) {
    if (-not (Test-Path -LiteralPath $d)) { New-Item -ItemType Directory -Path $d -Force | Out-Null }
}

Add-Type -AssemblyName PresentationFramework, PresentationCore, WindowsBase, System.Xaml

# Folder picker: when this tool needs the user to choose a folder, use
#   $dlg = New-Object HomeTools.FolderDialog; $dlg.Description = '...'; if ($dlg.ShowDialog() -eq 'OK') { $dlg.SelectedPath }
# (Windows' own Explorer-style box), never System.Windows.Forms.FolderBrowserDialog.
# ---------------------------------------------------------------------------
#  Home Tools folder picker (shared helper, v1.00)
#
#  Windows' own Explorer-style "Select Folder" box (IFileOpenDialog with
#  FOS_PICKFOLDERS) in place of the old "Browse For Folder" tree.
#
#  HomeTools.FolderDialog has the same members as
#  System.Windows.Forms.FolderBrowserDialog, so a tool swaps
#      New-Object System.Windows.Forms.FolderBrowserDialog
#  for
#      New-Object HomeTools.FolderDialog
#  and keeps the rest of its code (Description, SelectedPath, ShowDialog,
#  Dispose, the "-eq 'OK'" checks).
#
#  - Description becomes the box's title; SelectedPath is where it opens
#    (or the nearest folder above it that still exists).
#  - ShowDialog() / ShowDialog($owner): $owner can be a WinForms form, a WPF
#    window, a window handle or nothing (then the active window owns it).
#  - Returns [System.Windows.Forms.DialogResult] OK / Cancel when WinForms is
#    loaded, or the text 'OK' / 'Cancel' when it isn't (compares the same).
#  - No generic collections, so it compiles in Windows PowerShell 5.1 and
#    PowerShell 7 alike.
#
#  Canonical copy: E:\Created\_shared\Folder-Picker\Folder-Picker.ps1.
#  Tools are single-file builds, so each tool carries its own copy of this block.
# ---------------------------------------------------------------------------
if (-not ('HomeTools.FolderDialog' -as [type])) {
    Add-Type -TypeDefinition @'
using System;
using System.IO;
using System.Reflection;
using System.Runtime.InteropServices;
namespace HomeTools {
    [ComImport, Guid("DC1C5A9C-E88A-4dde-A5A1-60F82A20AEF7")] internal class FileOpenDialogCom { }
    [ComImport, Guid("43826D1E-E718-42EE-BC55-A1E261C37BFE"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    internal interface IShellItem {
        void BindToHandler(IntPtr pbc, ref Guid bhid, ref Guid riid, out IntPtr ppv);
        void GetParent(out IShellItem ppsi);
        void GetDisplayName(uint sigdnName, [MarshalAs(UnmanagedType.LPWStr)] out string ppszName);
        void GetAttributes(uint sfgaoMask, out uint psfgaoAttribs);
        void Compare(IShellItem psi, uint hint, out int piOrder);
    }
    [ComImport, Guid("42f85136-db7e-439c-85f1-e4075d135fc8"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    internal interface IFileOpenDialog {
        [PreserveSig] int Show(IntPtr parent);
        void SetFileTypes(uint cFileTypes, IntPtr rgFilterSpec);
        void SetFileTypeIndex(uint iFileType);
        void GetFileTypeIndex(out uint piFileType);
        void Advise(IntPtr pfde, out uint pdwCookie);
        void Unadvise(uint dwCookie);
        void SetOptions(uint fos);
        void GetOptions(out uint pfos);
        void SetDefaultFolder(IShellItem psi);
        void SetFolder(IShellItem psi);
        void GetFolder(out IShellItem ppsi);
        void GetCurrentSelection(out IShellItem ppsi);
        void SetFileName([MarshalAs(UnmanagedType.LPWStr)] string pszName);
        void GetFileName([MarshalAs(UnmanagedType.LPWStr)] out string pszName);
        void SetTitle([MarshalAs(UnmanagedType.LPWStr)] string pszTitle);
        void SetOkButtonLabel([MarshalAs(UnmanagedType.LPWStr)] string pszText);
        void SetFileNameLabel([MarshalAs(UnmanagedType.LPWStr)] string pszLabel);
        void GetResult(out IShellItem ppsi);
    }
    public class FolderDialog : IDisposable {
        [DllImport("shell32.dll", CharSet = CharSet.Unicode, PreserveSig = false)]
        private static extern void SHCreateItemFromParsingName(string pszPath, IntPtr pbc, ref Guid riid, out IShellItem ppv);
        [DllImport("user32.dll")] private static extern IntPtr GetActiveWindow();

        public string Description = "";
        public string SelectedPath = "";
        public string InitialDirectory = "";
        public string OkButtonLabel = "";
        public bool ShowNewFolderButton = true;      // kept for FolderBrowserDialog code; the new box always has New folder
        public bool UseDescriptionForTitle = true;
        public bool AutoUpgradeEnabled = true;      // kept for FolderBrowserDialog code; always the new box
        public object RootFolder;                    // kept for FolderBrowserDialog code; not used
        public object Tag;

        public object ShowDialog() { return ShowDialog(null); }

        public object ShowDialog(object owner) {
            IFileOpenDialog dlg = (IFileOpenDialog)new FileOpenDialogCom();
            try {
                uint options;
                dlg.GetOptions(out options);
                dlg.SetOptions(options | 0x20 | 0x40 | 0x800);   // pick folders, file system only, must exist
                if (!string.IsNullOrEmpty(Description)) { dlg.SetTitle(Description.Replace("\r", " ").Replace("\n", " ")); }
                if (!string.IsNullOrEmpty(OkButtonLabel)) { dlg.SetOkButtonLabel(OkButtonLabel); }
                string start = NearestFolder(string.IsNullOrEmpty(SelectedPath) ? InitialDirectory : SelectedPath);
                if (start != null) {
                    try { Guid g = typeof(IShellItem).GUID; IShellItem item; SHCreateItemFromParsingName(start, IntPtr.Zero, ref g, out item); dlg.SetFolder(item); }
                    catch (Exception) { }
                }
                if (dlg.Show(OwnerHandle(owner)) != 0) { return Result("Cancel"); }
                IShellItem result;
                dlg.GetResult(out result);
                string path;
                result.GetDisplayName(0x80058000, out path);   // SIGDN_FILESYSPATH
                SelectedPath = path;
                return Result("OK");
            } finally { Marshal.ReleaseComObject(dlg); }
        }

        public void Reset() { Description = ""; SelectedPath = ""; InitialDirectory = ""; OkButtonLabel = ""; }
        public void Dispose() { }

        private static string NearestFolder(string path) {
            try {
                string p = string.IsNullOrEmpty(path) ? null : path.Trim().Trim('"');
                while (!string.IsNullOrEmpty(p)) {
                    if (Directory.Exists(p)) { return p; }
                    p = Path.GetDirectoryName(p);
                }
            } catch (Exception) { }
            return null;
        }

        private static IntPtr OwnerHandle(object owner) {
            try {
                if (owner is IntPtr) { return (IntPtr)owner; }
                if (owner != null) {
                    PropertyInfo h = owner.GetType().GetProperty("Handle");
                    if (h != null && h.PropertyType == typeof(IntPtr)) { return (IntPtr)h.GetValue(owner, null); }
                    Type helper = FindType("System.Windows.Interop.WindowInteropHelper");   // WPF window
                    if (helper != null) {
                        object w = Activator.CreateInstance(helper, new object[] { owner });
                        return (IntPtr)helper.GetProperty("Handle").GetValue(w, null);
                    }
                }
            } catch (Exception) { }
            return GetActiveWindow();
        }

        private static object Result(string name) {
            Type t = FindType("System.Windows.Forms.DialogResult");
            if (t != null) { return Enum.Parse(t, name); }
            return name;
        }

        private static Type FindType(string fullName) {
            foreach (Assembly a in AppDomain.CurrentDomain.GetAssemblies()) {
                Type t = a.GetType(fullName, false);
                if (t != null) { return t; }
            }
            return null;
        }
    }
}
'@
}

# ---------------------------------------------------------------------------
#  The engine (C#, so reading a big music folder runs in the background and the
#  window stays responsive): reading tags, working out each file's version,
#  grouping the versions of a song, the scan cache and the MusicBrainz checks.
#  tools\Test-Detection.ps1 loads this same text to test it.
# ---------------------------------------------------------------------------
$script:EngineSource = @'
using System;
using System.Collections.Concurrent;
using System.Collections.Generic;
using System.ComponentModel;
using System.Globalization;
using System.IO;
using System.Linq;
using System.Net;
using System.Runtime.InteropServices;
using System.Text;
using System.Text.RegularExpressions;
using System.Threading;
using System.Threading.Tasks;
using System.Web.Script.Serialization;

namespace ExtMix {

    /// <summary>The kinds of version, their names, their order and which tab shows them.</summary>
    public static class Kinds {
        public static readonly string[] Codes = { "extended", "12inch", "maxi", "club", "longer", "remix", "dub", "instrumental", "radio", "standard" };
        static readonly Dictionary<string, string> labels = new Dictionary<string, string> {
            { "extended", "Extended" }, { "12inch", "12-inch" }, { "maxi", "Maxi" }, { "club", "Club mix" }, { "longer", "Longer" },
            { "remix", "Remix" }, { "dub", "Dub" }, { "instrumental", "Instrumental" }, { "radio", "Radio edit" }, { "standard", "Standard" } };
        static readonly Dictionary<string, string> colours = new Dictionary<string, string>();
        public static string Label(string code) { string s; return labels.TryGetValue(code ?? "", out s) ? s : "Standard"; }
        public static int Order(string code) { int i = Array.IndexOf(Codes, code ?? ""); return i < 0 ? Codes.Length : i; }
        public static void SetColour(string code, string colour) { colours[code] = colour; }
        public static string Colour(string code) { string s; return colours.TryGetValue(code ?? "", out s) ? s : "#6B7577"; }
        /// <summary>A long version: what the "Radio edit only" tab looks for.</summary>
        public static bool IsLong(string code) { return code == "extended" || code == "12inch" || code == "maxi" || code == "club" || code == "longer"; }
        public static bool InTab(string tab, string code) {
            switch (tab) {
                case "extended": return code == "extended" || code == "longer";
                case "12inch": return code == "12inch" || code == "maxi";
                case "remix": return code == "remix" || code == "club";
                case "dub": return code == "dub" || code == "instrumental";
                default: return true;
            }
        }
    }

    /// <summary>Works out a file's version from its title, file name and album, and the song it is a version of.</summary>
    public static class Detect {
        const RegexOptions O = RegexOptions.IgnoreCase | RegexOptions.CultureInvariant;
        // Inches: 12", 12'', 12", 12in, 12 inch, 12-inch, twelve inch.
        const string Inch = @"\s*(?:""|''|\u201C|\u201D|\u2033|'|\u2019|`|-?\s*inch(?:es)?\b|-?\s*ins?\b)";
        static readonly Regex Brackets = new Regex(@"[\(\[\{]([^\(\)\[\]\{\}]*)[\)\]\}]", O);
        static readonly Regex DashTail = new Regex(@"\s[-\u2013\u2014]\s+((?:(?!\s[-\u2013\u2014]\s).)+)$", O);
        static readonly Regex Twelve = new Regex(@"(?<![\d.,])12" + Inch + @"|\btwelve[\s-]*inch\b", O);
        static readonly Regex Seven = new Regex(@"(?<![\d.,])7" + Inch + @"|\bseven[\s-]*inch\b", O);
        static readonly Regex Extended = new Regex(@"\bextended\b|\bext\.?\s*(?:mix|version|vers)\b|\blong(?:er)?\s+(?:version|mix|edit)\b|\bfull[\s-]*length\b|\bfull\s+version\b|\bdisco\s+(?:mix|version)\b", O);
        static readonly Regex Maxi = new Regex(@"\bmaxi\b", O);
        static readonly Regex Club = new Regex(@"\bclub\s*(?:mix|version|edit|remix)\b|\bdance\s+(?:mix|version)\b", O);
        static readonly Regex Dub = new Regex(@"\bdub\b", O);
        static readonly Regex Instrumental = new Regex(@"\binstrumental\b|\binst\.?(?=\s|$)|\bbacking\s+track\b", O);
        static readonly Regex Radio = new Regex(@"\bradio\s*(?:edit|version|mix|cut)\b|\b(?:single|short)\s*(?:version|edit|mix)\b|\bAM\s+version\b|^\s*edit(?:ed)?\s*$", O);
        static readonly Regex Plain = new Regex(@"^\s*(?:original|album|lp)\s+(?:mix|version)\s*$", O);
        static readonly Regex Remix = new Regex(@"\bre-?mix(?:ed)?\b|\bmix\b|\bre-?edit\b|\brework(?:ed)?\b|\bmega-?mix\b|\b\w+\s+edit\b", O);
        // On an album name only the clearer words count ("Extended Edition" is a deluxe album, not a mix).
        static readonly Regex AlbumTwelve = new Regex(@"(?<![\d.,])12" + Inch + @"\s*(?:mix|mixes|version|versions|single|singles|collection|album)?|\btwelve[\s-]*inch\b", O);
        static readonly Regex AlbumExtended = new Regex(@"\bextended\s+(?:mix|mixes|version|versions)\b", O);
        static readonly Regex Feat = new Regex(@"\s+(?:feat\.?|ft\.?|featuring)\s+.*$", O);
        static readonly Regex TailExtras = new Regex(@"\b(?:remaster(?:ed)?|live|mono|stereo|version|mix|edit|demo|acoustic|bonus|single|album|feat\.?|ft\.?|featuring|instrumental|dub|extended|radio|remix|\d{4})\b|(?<![\d.,])(?:7|12)" + Inch, O);
        static readonly Regex TrackNo = new Regex(@"^\s*(?:\d{1,3}|[A-D]\d{1,2})(?:\s*[-._)]\s*|\s+)(?=\S)", O);

        /// <summary>The parts of a title that name a version: the text in brackets and anything after " - ".</summary>
        public static List<string> VersionParts(string title) {
            List<string> parts = new List<string>();
            if (string.IsNullOrEmpty(title)) return parts;
            foreach (Match m in Brackets.Matches(title)) { string p = m.Groups[1].Value.Trim(); if (p.Length > 0) parts.Add(p); }
            string rest = Brackets.Replace(title, " ").Trim();
            Match d = DashTail.Match(rest);
            if (d.Success) parts.Add(d.Groups[1].Value.Trim());
            return parts;
        }

        /// <summary>The kind of version one piece of text names, or "standard".</summary>
        public static string Classify(string text) {
            if (string.IsNullOrEmpty(text)) return "standard";
            if (Dub.IsMatch(text)) return "dub";
            if (Instrumental.IsMatch(text)) return "instrumental";
            if (Seven.IsMatch(text)) return "radio";
            if (Twelve.IsMatch(text)) return "12inch";
            if (Extended.IsMatch(text)) return "extended";
            if (Maxi.IsMatch(text)) return "maxi";
            if (Club.IsMatch(text)) return "club";
            if (Radio.IsMatch(text)) return "radio";
            if (Plain.IsMatch(text)) return "standard";   // "Original Mix", "Album Version"
            if (Remix.IsMatch(text)) return "remix";
            return "standard";
        }

        /// <summary>A file name without its folder or extension (by hand: Path's own methods refuse some characters).</summary>
        static string BareName(string path) {
            if (string.IsNullOrEmpty(path)) return "";
            string n = path.Substring(path.LastIndexOfAny(new char[] { '\\', '/' }) + 1);
            int dot = n.LastIndexOf('.');
            return dot > 0 ? n.Substring(0, dot) : n;
        }

        /// <summary>The kind of version, and the words that gave it away (for the tooltip).</summary>
        public static string[] Kind(string title, string fileName, string album) {
            List<string> parts = VersionParts(title);
            string name = BareName(fileName);
            foreach (Match m in Brackets.Matches(name)) { string p = m.Groups[1].Value.Trim(); if (p.Length > 0) parts.Add(p); }
            string best = "standard", why = "";
            foreach (string p in parts) {
                string k = Classify(p);
                if (k != "standard" && (best == "standard" || Kinds.Order(k) < Kinds.Order(best))) { best = k; why = p; }
            }
            if (best == "standard" && !string.IsNullOrEmpty(album)) {
                if (AlbumTwelve.IsMatch(album)) { best = "12inch"; why = "album: " + album; }
                else if (AlbumExtended.IsMatch(album)) { best = "extended"; why = "album: " + album; }
                else if (Maxi.IsMatch(album)) { best = "maxi"; why = "album: " + album; }
            }
            return new string[] { best, why };
        }

        /// <summary>The song's name without its version, "feat." guests or remaster notes: "Relax (12" Mix)" -> "Relax".</summary>
        public static string CleanTitle(string title) {
            if (string.IsNullOrEmpty(title)) return "";
            string t = Brackets.Replace(title, " ");
            t = Regex.Replace(t, @"[\(\[\{].*$", " ");   // a bracket left open
            for (int i = 0; i < 3; i++) {
                Match d = DashTail.Match(t.Trim());
                if (!d.Success || !TailExtras.IsMatch(d.Groups[1].Value)) break;
                t = t.Trim().Substring(0, d.Index);
            }
            t = Feat.Replace(t, "");
            t = Regex.Replace(t, @"\s+", " ").Trim().Trim('-', '\u2013', '\u2014', ' ');
            return t.Length > 0 ? t : title.Trim();
        }

        /// <summary>Lower case, no accents or punctuation, "&" as "and", single spaces.</summary>
        public static string Fold(string s) {
            if (string.IsNullOrEmpty(s)) return "";
            string d = s.ToLowerInvariant().Replace("&", " and ").Replace("+", " and ").Normalize(NormalizationForm.FormD);
            StringBuilder sb = new StringBuilder(d.Length);
            foreach (char c in d) {
                UnicodeCategory u = CharUnicodeInfo.GetUnicodeCategory(c);
                if (u == UnicodeCategory.NonSpacingMark) continue;
                if (c == '\'' || c == '\u2019' || c == '`' || c == '.') continue;   // don't -> dont, U.S.A. -> usa
                sb.Append(char.IsLetterOrDigit(c) ? c : ' ');
            }
            return Regex.Replace(sb.ToString(), @"\s+", " ").Trim();
        }

        public static string TitleKey(string title) {
            string k = Fold(CleanTitle(title));
            if (k.StartsWith("the ")) k = k.Substring(4);
            return k;
        }

        public static string ArtistKey(string artist) {
            if (string.IsNullOrEmpty(artist)) return "";
            string a = artist.Split(';')[0];   // several artists: the first
            a = Regex.Replace(a, @"\s+(?:feat\.?|ft\.?|featuring|vs\.?|versus|with)\s+.*$", "", O);
            string k = Fold(a);
            if (k.StartsWith("the ")) k = k.Substring(4);
            return k;
        }

        public static string SongKey(string artist, string title) { return ArtistKey(artist) + "|" + TitleKey(title); }

        /// <summary>Artist and title from a file name when there are no tags: "03 - Artist - Title.mp3", or Artist\Album\Title.mp3.</summary>
        public static string[] FromFileName(string path) {
            string name = BareName(path);
            name = TrackNo.Replace(name, "").Trim();
            string[] bits = Regex.Split(name, @"\s+[-\u2013\u2014]\s+");
            if (bits.Length >= 2) return new string[] { bits[0].Trim(), string.Join(" - ", bits, 1, bits.Length - 1).Trim() };
            string artist = "";
            try {
                DirectoryInfo album = Directory.GetParent(path);
                if (album != null && album.Parent != null) artist = album.Parent.Name;
            } catch (Exception) { /* no folder above: the artist is left blank */ }
            return new string[] { artist, name };
        }
    }

    /// <summary>One music file.</summary>
    public class Track : INotifyPropertyChanged {
        public event PropertyChangedEventHandler PropertyChanged;
        void Changed(string n) { PropertyChangedEventHandler h = PropertyChanged; if (h != null) h(this, new PropertyChangedEventArgs(n)); }
        string kind = "standard", online = "";
        public string Path { get; set; }
        public long Size { get; set; }
        public long Ticks { get; set; }
        public string Artist { get; set; }
        public string Title { get; set; }
        public string Album { get; set; }
        public int YearNum { get; set; }
        public double Seconds { get; set; }
        public bool FromTags { get; set; }
        public string DetectedKind { get; set; }
        public string Why { get; set; }
        public string SongKey { get; set; }
        public string SongName { get; set; }
        public bool Ignored { get; set; }
        internal string Search;
        public Track() { Path = ""; Artist = ""; Title = ""; Album = ""; DetectedKind = "standard"; Why = ""; SongKey = ""; SongName = ""; }
        public string Kind { get { return kind; } set { kind = value ?? "standard"; Changed("Kind"); Changed("Version"); Changed("VersionOrder"); Changed("PillColour"); Changed("VersionTip"); } }
        public string Version { get { return Kinds.Label(kind); } }
        public int VersionOrder { get { return Kinds.Order(kind); } }
        public string PillColour { get { return Kinds.Colour(kind); } }
        public string VersionTip {
            get {
                if (Ignored) return "You marked this as not a match, so it counts as an ordinary version. Settings can put it back.";
                if (kind == "longer") return "No version words in the name, but it's much longer than your shortest copy of this song.";
                if (kind == "standard") return "No version words found in the title, file name or album.";
                return "Found in: " + Why;
            }
        }
        public string Display { get { return Title.Length > 0 ? Title : System.IO.Path.GetFileNameWithoutExtension(Path); } }
        public string Year { get { return YearNum > 0 ? YearNum.ToString(CultureInfo.InvariantCulture) : ""; } }
        public string Length { get { return Clock(Seconds); } }
        public string FileName { get { return System.IO.Path.GetFileName(Path); } }
        public string Folder { get { return System.IO.Path.GetDirectoryName(Path); } }
        public string Online { get { return online; } set { online = value ?? ""; Changed("Online"); } }
        /// <summary>Album (year), then the file name: the second line in the details.</summary>
        public string DetailLine {
            get {
                string a = Album.Length > 0 ? Album : "(no album)";
                if (YearNum > 0) a += " (" + YearNum + ")";
                return a + "  \u00B7  " + FileName;
            }
        }
        public static string Clock(double s) {
            if (s <= 0 || double.IsNaN(s)) return "";
            TimeSpan t = TimeSpan.FromSeconds(Math.Round(s));
            return t.TotalHours >= 1 ? string.Format("{0}:{1:00}:{2:00}", (int)t.TotalHours, t.Minutes, t.Seconds) : string.Format("{0}:{1:00}", t.Minutes, t.Seconds);
        }
        /// <summary>Fills in the version, song name and song key from the tags.</summary>
        public void Work() {
            if (Title.Length == 0 || Artist.Length == 0) {
                string[] g = Detect.FromFileName(Path);
                if (Artist.Length == 0) Artist = g[0];
                if (Title.Length == 0) Title = g[1];
            }
            string[] k = Detect.Kind(Title, Path, Album);
            DetectedKind = k[0]; Why = k[1];
            SongName = Detect.CleanTitle(Title);
            SongKey = Detect.SongKey(Artist, Title);
            Search = Detect.Fold(Artist + " " + Title + " " + Album + " " + System.IO.Path.GetFileName(Path));
        }
    }

    /// <summary>Makes the Export web page: one self-contained .html file (its own CSS and a little script, nothing from the internet).</summary>
    public static class HtmlReport {
        public static string E(string s) { return WebUtility.HtmlEncode(s ?? ""); }

        /// <summary>How many rows of each version, in the usual order: "extended=2", ...; only the ones found.</summary>
        public static List<KeyValuePair<string, int>> Counts(IList<Track> rows) {
            Dictionary<string, int> n = new Dictionary<string, int>();
            foreach (Track t in rows) { int c; n.TryGetValue(t.Kind, out c); n[t.Kind] = c + 1; }
            List<KeyValuePair<string, int>> list = new List<KeyValuePair<string, int>>();
            foreach (string k in Kinds.Codes) { int c; if (n.TryGetValue(k, out c)) list.Add(new KeyValuePair<string, int>(k, c)); }
            return list;
        }

        /// <summary>Rows grouped by song (same song by the same artist), songs A to Z, versions longest kind first.</summary>
        public static List<List<Track>> Groups(IList<Track> rows) {
            Dictionary<string, List<Track>> g = new Dictionary<string, List<Track>>();
            List<string> order = new List<string>();
            foreach (Track t in rows) {
                string key = t.SongKey.Length > 0 ? t.SongKey : t.Path;
                List<Track> l;
                if (!g.TryGetValue(key, out l)) { l = new List<Track>(); g[key] = l; order.Add(key); }
                l.Add(t);
            }
            List<List<Track>> all = order.Select(k => g[k].OrderBy(t => t.VersionOrder).ThenByDescending(t => t.Seconds).ToList()).ToList();
            return all.OrderBy(l => SongOf(l[0]), StringComparer.CurrentCultureIgnoreCase).ThenBy(l => l[0].Artist, StringComparer.CurrentCultureIgnoreCase).ToList();
        }
        static string SongOf(Track t) { return t.SongName.Length > 0 ? t.SongName : t.Display; }

        public static string Build(IList<Track> rows, string heading, string shows, string madeOn, int folders, string appLine) {
            List<List<Track>> groups = Groups(rows);
            StringBuilder b = new StringBuilder();
            b.Append("<!DOCTYPE html>\n<html lang=\"en\">\n<head>\n<meta charset=\"utf-8\">\n<meta name=\"viewport\" content=\"width=device-width, initial-scale=1\">\n");
            b.Append("<title>").Append(E(heading + " - " + shows)).Append("</title>\n<style>\n").Append(Css).Append("</style>\n</head>\n<body>\n");
            b.Append("<header><h1>").Append(E(heading)).Append("</h1><p>").Append(E(shows)).Append(" &middot; made ").Append(E(madeOn)).Append("</p></header>\n<main>\n");
            b.Append("<section class=\"sum\"><p><b>").Append(rows.Count).Append("</b> ").Append(rows.Count == 1 ? "file" : "files")
             .Append(" &middot; <b>").Append(groups.Count).Append("</b> ").Append(groups.Count == 1 ? "song" : "songs")
             .Append(" &middot; from <b>").Append(folders).Append("</b> music ").Append(folders == 1 ? "folder" : "folders").Append("</p>\n<p class=\"chips\">");
            foreach (KeyValuePair<string, int> c in Counts(rows))
                b.Append("<span class=\"pill\" style=\"background:").Append(E(Kinds.Colour(c.Key))).Append("\">").Append(E(Kinds.Label(c.Key))).Append(" ").Append(c.Value).Append("</span> ");
            b.Append("</p></section>\n");
            b.Append("<div class=\"tools\"><input id=\"q\" type=\"search\" placeholder=\"Search songs, artists, albums or files\" aria-label=\"Search\"><button id=\"clear\" type=\"button\">Clear</button><span id=\"shown\"></span></div>\n");
            b.Append("<table id=\"t\">\n<thead><tr><th data-k=\"0\">Song</th><th data-k=\"1\">Artist</th><th data-k=\"2\" class=\"n\">Year</th><th data-k=\"3\">Version</th><th data-k=\"4\" class=\"n\">Length</th><th data-k=\"5\">Album</th><th data-k=\"6\">Online</th><th data-k=\"7\">File</th></tr></thead>\n");
            foreach (List<Track> g in groups) {
                Track f = g[0];
                b.Append("<tbody><tr class=\"g\"><td colspan=\"8\">").Append(E(SongOf(f))).Append(" <span>").Append(E(f.Artist)).Append(" &middot; ")
                 .Append(g.Count).Append(g.Count == 1 ? " version" : " versions").Append("</span></td></tr>\n");
                foreach (Track t in g) {
                    b.Append("<tr><td>").Append(E(t.Display)).Append("</td><td>").Append(E(t.Artist))
                     .Append("</td><td class=\"n\">").Append(E(t.Year))
                     .Append("</td><td data-v=\"").Append(t.VersionOrder).Append("\"><span class=\"pill\" style=\"background:").Append(E(t.PillColour)).Append("\">").Append(E(t.Version)).Append("</span>")
                     .Append("</td><td class=\"n\" data-v=\"").Append(Math.Round(t.Seconds).ToString(CultureInfo.InvariantCulture)).Append("\">").Append(E(t.Length))
                     .Append("</td><td>").Append(E(t.Album)).Append("</td><td>").Append(E(t.Online))
                     .Append("</td><td class=\"file\">").Append(E(t.FileName)).Append("</td></tr>\n");
                }
                b.Append("</tbody>\n");
            }
            b.Append("</table>\n<p id=\"none\" hidden>Nothing matches the search.</p>\n</main>\n<footer>").Append(E(appLine)).Append("</footer>\n<script>\n").Append(Js).Append("</script>\n</body>\n</html>\n");
            return b.ToString();
        }

        const string Css = @":root{--page:#EFF6F5;--card:#FFFFFF;--ink:#101A19;--soft:#4A5056;--line:#D0E1DF;--band:#F4FAF9;--accent:#127A73;--head:#127A73;--sel:#B6E2DF}
@media (prefers-color-scheme:dark){:root{--page:#0F1617;--card:#172122;--ink:#F2F4F5;--soft:#C8CDD2;--line:#2A3739;--band:#1B2728;--accent:#5FD4CB;--head:#127A73;--sel:#145753}}
*{box-sizing:border-box}body{margin:0;background:var(--page);color:var(--ink);font:15px/1.45 'Segoe UI',system-ui,sans-serif}
header{background:var(--head);color:#fff;padding:22px 32px;border-bottom:4px solid #1AA39A}header h1{margin:0;font-size:24px;font-weight:600}header p{margin:4px 0 0;opacity:.95}
main{padding:20px 32px 32px}.sum p{margin:0 0 8px}.chips .pill{margin:0 4px 4px 0}
.pill{display:inline-block;color:#fff;font-size:12px;font-weight:700;padding:2px 9px;border-radius:10px;white-space:nowrap;-webkit-print-color-adjust:exact;print-color-adjust:exact}
.tools{display:flex;gap:8px;align-items:center;margin:16px 0 12px}#q{flex:0 1 380px;padding:7px 10px;border:1px solid var(--line);border-radius:6px;background:var(--card);color:var(--ink);font:inherit}
#clear{padding:7px 14px;border:1px solid var(--line);border-radius:6px;background:var(--card);color:var(--ink);font:inherit;cursor:pointer}#shown{color:var(--soft);margin-left:6px}
table{width:100%;border-collapse:collapse;background:var(--card);border:1px solid var(--line);border-radius:8px}
th{text-align:left;color:var(--soft);font-weight:600;padding:9px 10px;border-bottom:1px solid var(--line);cursor:pointer;user-select:none;white-space:nowrap}th:hover{color:var(--accent)}
th.up::after{content:' \25B2';color:var(--accent);font-size:10px}th.down::after{content:' \25BC';color:var(--accent);font-size:10px}
td{padding:6px 10px;border-bottom:1px solid var(--line);vertical-align:middle}.n{text-align:right;font-variant-numeric:tabular-nums}
tbody tr:not(.g){cursor:pointer}tbody tr:not(.g):hover td{background:var(--band)}tbody tr.sel td,tbody tr.sel:hover td{background:var(--sel)}
tr.g td{background:var(--band);color:var(--accent);font-weight:600;padding-top:10px}tr.g span{color:var(--soft);font-weight:400}
td.file{color:var(--soft);font-size:13px;word-break:break-all}td:nth-child(2){white-space:nowrap}footer{color:var(--soft);font-size:13px;padding:0 32px 24px}#none{color:var(--soft)}
@media print{.tools{display:none}body{background:#fff;color:#000;font-size:11px}header{background:#127A73;-webkit-print-color-adjust:exact;print-color-adjust:exact}main,footer{padding-left:0;padding-right:0}tbody{break-inside:avoid}table{border:0}}
";

        const string Js = @"(function(){
var q=document.getElementById('q'),t=document.getElementById('t'),shown=document.getElementById('shown'),none=document.getElementById('none');
var bodies=[].slice.call(t.tBodies);
function filter(){var w=q.value.toLowerCase().split(/\s+/).filter(Boolean),files=0,songs=0;
bodies.forEach(function(b){var any=false;[].slice.call(b.rows).forEach(function(r){if(r.className=='g')return;
var s=(b.rows[0].textContent+' '+r.textContent).toLowerCase(),ok=w.every(function(x){return s.indexOf(x)>=0});r.hidden=!ok;if(ok){any=true;files++}});
b.hidden=!any;if(any)songs++});function pl(n,a,b){return n+' '+(n==1?a:b)}shown.textContent=w.length?pl(files,'file','files')+' in '+pl(songs,'song','songs')+(files==1?' matches':' match'):'';none.hidden=songs>0}
q.addEventListener('input',filter);
t.addEventListener('click',function(e){var r=e.target.closest('tr');if(!r||!r.parentNode||r.parentNode.tagName!='TBODY'||r.className=='g')return;var was=r.classList.contains('sel');[].slice.call(t.querySelectorAll('tr.sel')).forEach(function(x){x.classList.remove('sel')});if(!was)r.classList.add('sel')});document.getElementById('clear').addEventListener('click',function(){q.value='';filter();q.focus()});
function val(r,k){var c=r.cells[k];return c.hasAttribute('data-v')?parseFloat(c.getAttribute('data-v')):k==2?(parseInt(c.textContent,10)||0):c.textContent.toLowerCase()}
function cmp(a,b){return typeof a=='number'?a-b:a.localeCompare(b)}
[].slice.call(t.tHead.rows[0].cells).forEach(function(h){h.addEventListener('click',function(){var k=+h.getAttribute('data-k'),up=!h.classList.contains('up');
[].slice.call(t.tHead.rows[0].cells).forEach(function(x){x.classList.remove('up','down')});h.classList.add(up?'up':'down');var d=up?1:-1;
bodies.forEach(function(b){var rs=[].slice.call(b.rows,1);rs.sort(function(x,y){return d*cmp(val(x,k),val(y,k))});rs.forEach(function(r){b.appendChild(r)})});
bodies.sort(function(x,y){return d*cmp(val(x.rows[1],k),val(y.rows[1],k))});bodies.forEach(function(b){t.appendChild(b)})})});
})();
";
    }

    /// <summary>Reads tags with Windows' own property system (MP3, FLAC, M4A, WAV), plus a small Ogg Vorbis/Opus reader.</summary>
    public static class Tags {
        [ComImport, Guid("886D8EEB-8CF2-4446-8D02-CDBA1DBDCF99"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
        interface IPropertyStore {
            [PreserveSig] int GetCount(out uint count);
            [PreserveSig] int GetAt(uint index, out PropKey key);
            [PreserveSig] int GetValue(ref PropKey key, out PropVariant value);
            [PreserveSig] int SetValue(ref PropKey key, ref PropVariant value);
            [PreserveSig] int Commit();
        }
        [StructLayout(LayoutKind.Sequential, Pack = 4)] struct PropKey { public Guid Fmt; public uint Pid; public PropKey(string g, uint p) { Fmt = new Guid(g); Pid = p; } }
        [StructLayout(LayoutKind.Sequential)] struct PropVariant { public ushort Vt; ushort r1, r2, r3; public IntPtr P1; public IntPtr P2; }
        [DllImport("shell32.dll", CharSet = CharSet.Unicode)] static extern int SHGetPropertyStoreFromParsingName(string path, IntPtr pbc, int flags, ref Guid riid, out IPropertyStore store);
        [DllImport("propsys.dll", CharSet = CharSet.Unicode)] static extern int PropVariantToStringAlloc(ref PropVariant pv, out IntPtr text);
        [DllImport("propsys.dll")] static extern int PropVariantToUInt64(ref PropVariant pv, out ulong value);
        [DllImport("propsys.dll")] static extern int PropVariantToUInt32(ref PropVariant pv, out uint value);
        [DllImport("ole32.dll")] static extern int PropVariantClear(ref PropVariant pv);
        const string Music = "56A3372E-CE9C-11D2-9F0E-006097C686F6";
        static PropKey KTitle = new PropKey("F29F85E0-4FF9-1068-AB91-08002B27B3D9", 2);
        static PropKey KArtist = new PropKey(Music, 2);
        static PropKey KAlbum = new PropKey(Music, 4);
        static PropKey KYear = new PropKey(Music, 5);
        static PropKey KAlbumArtist = new PropKey(Music, 13);
        static PropKey KDuration = new PropKey("64440490-4C8B-11D1-8B70-080036B11A03", 3);

        public static readonly string[] Extensions = { ".mp3", ".flac", ".m4a", ".wav", ".ogg" };

        public static Track Read(FileInfo fi) {
            Track t = new Track();
            t.Path = fi.FullName; t.Size = fi.Length; t.Ticks = fi.LastWriteTimeUtc.Ticks;
            try { ReadShell(t); } catch (Exception) { /* Windows can't read its details: the file name is used */ }
            if (fi.Extension.Equals(".ogg", StringComparison.OrdinalIgnoreCase) && (t.Title.Length == 0 || t.Seconds <= 0)) {
                try { ReadOgg(t); } catch (Exception) { /* not an Ogg file that can be read: left as it is */ }
            }
            t.FromTags = t.Title.Length > 0;
            t.Work();
            return t;
        }

        static void ReadShell(Track t) {
            Guid iid = typeof(IPropertyStore).GUID;
            IPropertyStore store;
            if (SHGetPropertyStoreFromParsingName(t.Path, IntPtr.Zero, 0, ref iid, out store) != 0 || store == null) {
                if (SHGetPropertyStoreFromParsingName(t.Path, IntPtr.Zero, 0x40, ref iid, out store) != 0 || store == null) return;   // best effort
            }
            try {
                t.Title = Text(store, KTitle);
                t.Artist = Text(store, KArtist);
                if (t.Artist.Length == 0) t.Artist = Text(store, KAlbumArtist);
                t.Album = Text(store, KAlbum);
                t.YearNum = (int)Number(store, KYear);
                ulong d = Number(store, KDuration);
                if (d > 0) t.Seconds = d / 10000000.0;
            } finally { Marshal.ReleaseComObject(store); }
        }

        static string Text(IPropertyStore s, PropKey k) {
            PropVariant v;
            if (s.GetValue(ref k, out v) != 0) return "";
            try {
                if (v.Vt == 0) return "";
                IntPtr p;
                if (PropVariantToStringAlloc(ref v, out p) != 0 || p == IntPtr.Zero) return "";
                string r = Marshal.PtrToStringUni(p); Marshal.FreeCoTaskMem(p);
                return (r ?? "").Trim();
            } finally { PropVariantClear(ref v); }
        }

        static ulong Number(IPropertyStore s, PropKey k) {
            PropVariant v;
            if (s.GetValue(ref k, out v) != 0) return 0;
            try {
                if (v.Vt == 0) return 0;
                ulong n;
                if (PropVariantToUInt64(ref v, out n) == 0) return n;
                uint m;
                if (PropVariantToUInt32(ref v, out m) == 0) return m;
                return 0;
            } finally { PropVariantClear(ref v); }
        }

        /// <summary>Ogg Vorbis and Opus: the comment header (TITLE=, ARTIST=, ALBUM=, DATE=) and the length from the last page.</summary>
        public static void ReadOgg(Track t) {
            using (FileStream fs = new FileStream(t.Path, FileMode.Open, FileAccess.Read, FileShare.ReadWrite)) {
                byte[] head = new byte[(int)Math.Min(fs.Length, 512 * 1024)];
                int got = 0; while (got < head.Length) { int n = fs.Read(head, got, head.Length - got); if (n <= 0) break; got += n; }
                List<byte[]> packets = new List<byte[]>();
                MemoryStream cur = new MemoryStream();
                int pos = 0;
                while (pos + 27 <= got && packets.Count < 2) {
                    if (head[pos] != 'O' || head[pos + 1] != 'g' || head[pos + 2] != 'g' || head[pos + 3] != 'S') break;
                    int segs = head[pos + 26];
                    int data = pos + 27 + segs;
                    if (data > got) break;
                    for (int i = 0; i < segs && packets.Count < 2; i++) {
                        int len = head[pos + 27 + i];
                        if (data + len > got) { pos = got; break; }
                        cur.Write(head, data, len); data += len;
                        if (len < 255) { packets.Add(cur.ToArray()); cur = new MemoryStream(); }
                    }
                    int total = 0; for (int i = 0; i < segs; i++) total += head[pos + 27 + i];
                    pos = pos + 27 + segs + total;
                }
                if (packets.Count < 2) return;
                bool opus = Starts(packets[0], "OpusHead");
                double rate = opus ? 48000 : (packets[0].Length >= 16 ? BitConverter.ToUInt32(packets[0], 12) : 0);
                int preskip = opus && packets[0].Length >= 12 ? BitConverter.ToUInt16(packets[0], 10) : 0;
                byte[] c = packets[1];
                int at = opus ? 8 : 7;
                if (!(opus ? Starts(c, "OpusTags") : (c.Length > 7 && c[0] == 3 && Starts(c, 1, "vorbis")))) return;
                int vendor = (int)BitConverter.ToUInt32(c, at); at += 4 + vendor;
                int count = (int)BitConverter.ToUInt32(c, at); at += 4;
                for (int i = 0; i < count && at + 4 <= c.Length; i++) {
                    int len = (int)BitConverter.ToUInt32(c, at); at += 4;
                    if (len < 0 || at + len > c.Length) break;
                    string kv = Encoding.UTF8.GetString(c, at, len); at += len;
                    int eq = kv.IndexOf('='); if (eq <= 0) continue;
                    string key = kv.Substring(0, eq).ToUpperInvariant(), val = kv.Substring(eq + 1).Trim();
                    if (key == "TITLE" && t.Title.Length == 0) t.Title = val;
                    else if (key == "ARTIST" && t.Artist.Length == 0) t.Artist = val;
                    else if (key == "ALBUM" && t.Album.Length == 0) t.Album = val;
                    else if ((key == "DATE" || key == "YEAR") && t.YearNum == 0 && val.Length >= 4) { int y; if (int.TryParse(val.Substring(0, 4), out y)) t.YearNum = y; }
                }
                // The length: the last page's granule position, in samples.
                if (t.Seconds <= 0 && rate > 0) {
                    int tail = (int)Math.Min(fs.Length, 128 * 1024);
                    byte[] end = new byte[tail];
                    fs.Seek(-tail, SeekOrigin.End);
                    int e = 0; while (e < tail) { int n = fs.Read(end, e, tail - e); if (n <= 0) break; e += n; }
                    for (int i = e - 27; i >= 0; i--) {
                        if (end[i] == 'O' && end[i + 1] == 'g' && end[i + 2] == 'g' && end[i + 3] == 'S') {
                            long granule = BitConverter.ToInt64(end, i + 6);
                            if (granule > 0) t.Seconds = (granule - preskip) / rate;
                            break;
                        }
                    }
                }
            }
        }
        static bool Starts(byte[] b, string s) { return Starts(b, 0, s); }
        static bool Starts(byte[] b, int at, string s) {
            if (b.Length < at + s.Length) return false;
            for (int i = 0; i < s.Length; i++) if (b[at + i] != s[i]) return false;
            return true;
        }
    }

    /// <summary>What was read last time, so a rescan only reads new and changed files.</summary>
    public static class Cache {
        static string Clean(string s) { return (s ?? "").Replace('\t', ' ').Replace('\r', ' ').Replace('\n', ' '); }
        public static Dictionary<string, Track> Load(string path) {
            Dictionary<string, Track> d = new Dictionary<string, Track>(StringComparer.OrdinalIgnoreCase);
            if (!File.Exists(path)) return d;
            foreach (string line in File.ReadLines(path, Encoding.UTF8)) {
                string[] f = line.Split('\t');
                if (f.Length < 9 || f[0] == "#") continue;
                try {
                    Track t = new Track();
                    t.Path = f[0]; t.Size = long.Parse(f[1], CultureInfo.InvariantCulture); t.Ticks = long.Parse(f[2], CultureInfo.InvariantCulture);
                    t.Seconds = double.Parse(f[3], CultureInfo.InvariantCulture); t.YearNum = int.Parse(f[4], CultureInfo.InvariantCulture);
                    t.Artist = f[5]; t.Title = f[6]; t.Album = f[7]; t.FromTags = f[8] == "1";
                    t.Work();
                    d[t.Path] = t;
                } catch (Exception) { /* a damaged cache line: that file is read again */ }
            }
            return d;
        }
        public static void Save(string path, IEnumerable<Track> tracks) {
            string tmp = path + ".tmp";
            using (StreamWriter w = new StreamWriter(tmp, false, new UTF8Encoding(false))) {
                w.WriteLine("#\tExtended & 12-inch Mix Finder: what was read from your music (a cache; safe to delete)\t\t\t\t\t\t\t");
                foreach (Track t in tracks) {
                    w.WriteLine(string.Join("\t", new string[] { Clean(t.Path), t.Size.ToString(CultureInfo.InvariantCulture), t.Ticks.ToString(CultureInfo.InvariantCulture),
                        t.Seconds.ToString("0.###", CultureInfo.InvariantCulture), t.YearNum.ToString(CultureInfo.InvariantCulture),
                        Clean(t.FromTags ? t.Artist : ""), Clean(t.FromTags ? t.Title : ""), Clean(t.Album), t.FromTags ? "1" : "0" }));
                }
            }
            if (File.Exists(path)) File.Delete(path);
            File.Move(tmp, path);
        }
        /// <summary>The files from the cache that are in the music folders (what to show before a scan).</summary>
        public static List<Track> Pick(Dictionary<string, Track> cache, string[] folders) {
            return cache.Values.Where(t => Under(t.Path, folders)).ToList();
        }
        /// <summary>True when the path is in (or is) one of the folders.</summary>
        public static bool Under(string path, IEnumerable<string> folders) {
            foreach (string f in folders) {
                string root = f.TrimEnd('\\') + "\\";
                if (path.StartsWith(root, StringComparison.OrdinalIgnoreCase)) return true;
            }
            return false;
        }
    }

    /// <summary>Reads the music folders in the background: new and changed files are read, the rest come from the cache.</summary>
    public class ScanJob {
        public string[] Folders = new string[0];
        public string CachePath = "";
        public volatile int Total, Done, Fresh;
        public volatile bool Cancel, Finished, Listing = true;
        public volatile string Error = "";
        public List<Track> Result;
        public DateTime Started = DateTime.Now;

        public void Start() {
            Thread t = new Thread(Run);
            t.IsBackground = true;
            t.SetApartmentState(ApartmentState.MTA);
            t.Start();
        }

        void Walk(string dir, List<FileInfo> files) {
            Stack<DirectoryInfo> todo = new Stack<DirectoryInfo>();
            todo.Push(new DirectoryInfo(dir));
            while (todo.Count > 0 && !Cancel) {
                DirectoryInfo d = todo.Pop();
                try {
                    foreach (FileInfo f in d.EnumerateFiles()) {
                        if (Array.IndexOf(Tags.Extensions, f.Extension.ToLowerInvariant()) >= 0) { files.Add(f); Total = files.Count; }
                    }
                    foreach (DirectoryInfo s in d.EnumerateDirectories()) {
                        if ((s.Attributes & FileAttributes.System) != 0 && (s.Attributes & FileAttributes.Hidden) != 0) continue;
                        if (s.Name.StartsWith("$")) continue;
                        todo.Push(s);
                    }
                } catch (Exception) { }   // a folder we may not open
            }
        }

        void Run() {
            try {
                Dictionary<string, Track> old = Cache.Load(CachePath);
                List<FileInfo> files = new List<FileInfo>();
                foreach (string f in Folders) { if (Directory.Exists(f)) Walk(f, files); }
                Listing = false;
                Total = files.Count;
                Track[] got = new Track[files.Count];
                int done = 0, fresh = 0;
                Parallel.For(0, files.Count, new ParallelOptions { MaxDegreeOfParallelism = 4 }, (i, state) => {
                    if (Cancel) { state.Stop(); return; }
                    FileInfo fi = files[i];
                    Track t;
                    if (old.TryGetValue(fi.FullName, out t) && t.Size == fi.Length && t.Ticks == fi.LastWriteTimeUtc.Ticks) {
                        t.Path = fi.FullName;
                        got[i] = t;
                    } else {
                        try { got[i] = Tags.Read(fi); } catch (Exception) { /* a file that can't be read is left out (runs for every file, so not logged) */ }
                        Interlocked.Increment(ref fresh); Fresh = fresh;
                    }
                    Done = Interlocked.Increment(ref done);
                });
                if (Cancel) return;
                Result = got.Where(x => x != null).ToList();
                // Keep what's known about other folders (removed for now, or a drive that isn't connected).
                List<Track> keep = old.Values.Where(x => !Cache.Under(x.Path, Folders)).ToList();
                keep.AddRange(Result);
                try { Cache.Save(CachePath, keep); } catch (Exception e) { Error = "Couldn't save the cache: " + e.Message; }
            } catch (Exception e) { Error = e.Message; }
            finally { Finished = true; }
        }
    }

    /// <summary>All the files, grouped into songs, and what each tab shows.</summary>
    public class Library {
        public List<Track> Tracks = new List<Track>();
        public Dictionary<string, List<Track>> Groups = new Dictionary<string, List<Track>>();
        HashSet<string> longGroups = new HashSet<string>(), radioGroups = new HashSet<string>();

        public void SetTracks(IEnumerable<Track> tracks) { Tracks = tracks.ToList(); }

        /// <summary>Sets every file's kind (ignored files count as standard) and the "Longer" length hint, and groups them.</summary>
        public void Analyse(IEnumerable<string> ignoredFiles) {
            HashSet<string> ignored = new HashSet<string>(ignoredFiles ?? new string[0], StringComparer.OrdinalIgnoreCase);
            Groups = new Dictionary<string, List<Track>>();
            foreach (Track t in Tracks) {
                t.Ignored = ignored.Contains(t.Path);
                t.Kind = t.Ignored ? "standard" : t.DetectedKind;
                List<Track> g;
                if (!Groups.TryGetValue(t.SongKey, out g)) { g = new List<Track>(); Groups[t.SongKey] = g; }
                g.Add(t);
            }
            longGroups = new HashSet<string>(); radioGroups = new HashSet<string>();
            foreach (KeyValuePair<string, List<Track>> p in Groups) {
                List<Track> g = p.Value;
                double shortest = g.Where(x => x.Seconds > 0).Select(x => x.Seconds).DefaultIfEmpty(0).Min();
                if (g.Count > 1 && shortest >= 90) {
                    double gap = Math.Max(60, shortest * 0.25);
                    foreach (Track t in g) if (t.Kind == "standard" && !t.Ignored && t.Seconds >= shortest + gap) t.Kind = "longer";
                }
                if (g.Any(x => Kinds.IsLong(x.Kind))) longGroups.Add(p.Key);
                if (g.Any(x => x.Kind == "radio")) radioGroups.Add(p.Key);
            }
        }

        public List<Track> Versions(string songKey) {
            List<Track> g;
            if (!Groups.TryGetValue(songKey ?? "", out g)) return new List<Track>();
            return g.OrderByDescending(x => x.Seconds).ToList();
        }

        public bool HasLong(string songKey) { return longGroups.Contains(songKey ?? ""); }

        /// <summary>The Online column: marks is song key -> text ("2 longer", "none found"); other songs are blank.</summary>
        public void SetOnline(System.Collections.IDictionary marks) {
            foreach (Track t in Tracks) {
                object m = marks != null && marks.Contains(t.SongKey) ? marks[t.SongKey] : null;
                t.Online = m == null ? "" : m.ToString();
            }
        }

        bool Wanted(Track t, string tab, string[] words, HashSet<string> ignoredSongs, bool strictRadio) {
            if (tab == "radio") {
                if (longGroups.Contains(t.SongKey) || ignoredSongs.Contains(t.SongKey)) return false;
                if (strictRadio && !radioGroups.Contains(t.SongKey)) return false;
            } else if (!Kinds.InTab(tab, t.Kind)) return false;
            foreach (string w in words) if (t.Search.IndexOf(w, StringComparison.Ordinal) < 0) return false;
            return true;
        }

        static string[] Words(string search) { return Detect.Fold(search).Split(new char[] { ' ' }, StringSplitOptions.RemoveEmptyEntries); }

        /// <summary>What a tab shows, sorted by artist, song, then longest first.</summary>
        public List<Track> Filter(string tab, string search, IEnumerable<string> ignoredSongs, bool strictRadio) {
            string[] words = Words(search);
            HashSet<string> ig = new HashSet<string>(ignoredSongs ?? new string[0]);
            return Tracks.Where(t => Wanted(t, tab, words, ig, strictRadio))
                         .OrderBy(t => t.SongKey, StringComparer.Ordinal).ThenByDescending(t => t.Seconds).ToList();
        }

        public int Count(string tab, string search, IEnumerable<string> ignoredSongs, bool strictRadio) {
            string[] words = Words(search);
            HashSet<string> ig = new HashSet<string>(ignoredSongs ?? new string[0]);
            return Tracks.Count(t => Wanted(t, tab, words, ig, strictRadio));
        }
    }

    /// <summary>A recording found on MusicBrainz.</summary>
    public class Recording {
        public string Id { get; set; }
        public string Title { get; set; }
        public string Disambiguation { get; set; }
        public string Artist { get; set; }
        public double Seconds { get; set; }
        public string Release { get; set; }
        public int YearNum { get; set; }
        public int Score { get; set; }
        public string Kind { get; set; }
        public Recording() { Id = ""; Title = ""; Disambiguation = ""; Artist = ""; Release = ""; Kind = "standard"; }
        public string FullTitle { get { return Disambiguation.Length > 0 ? Title + " [" + Disambiguation + "]" : Title; } }
        public string Length { get { return Seconds > 0 ? Track.Clock(Seconds) : "length not known"; } }
        public string Version { get { return Kinds.Label(Kind); } }
        public string PillColour { get { return Kinds.Colour(Kind); } }
        public string Where { get { return (Release.Length > 0 ? Release : "no release listed") + (YearNum > 0 ? " (" + YearNum + ")" : ""); } }
    }

    /// <summary>MusicBrainz: the search address, reading its answer, and picking the longer versions you don't own.</summary>
    public static class MusicBrainz {
        static string Esc(string s) { return (s ?? "").Replace("\\", "\\\\").Replace("\"", "\\\""); }
        public static string SearchUrl(string artist, string song) {
            string q = "recording:\"" + Esc(song) + "\" AND artist:\"" + Esc(artist) + "\"";
            return "https://musicbrainz.org/ws/2/recording/?query=" + Uri.EscapeDataString(q) + "&fmt=json&limit=100";
        }
        public static string WebSearchUrl(string artist, string song) {
            string q = "recording:\"" + Esc(song) + "\" AND artist:\"" + Esc(artist) + "\"";
            return "https://musicbrainz.org/search?type=recording&method=advanced&query=" + Uri.EscapeDataString(q);
        }

        static string Str(Dictionary<string, object> d, string k) { object o; return d != null && d.TryGetValue(k, out o) && o != null ? Convert.ToString(o, CultureInfo.InvariantCulture) : ""; }

        public static List<Recording> Parse(string json) {
            List<Recording> list = new List<Recording>();
            JavaScriptSerializer js = new JavaScriptSerializer();
            js.MaxJsonLength = int.MaxValue;
            Dictionary<string, object> root = js.DeserializeObject(json) as Dictionary<string, object>;
            object recs;
            if (root == null || !root.TryGetValue("recordings", out recs) || !(recs is object[])) return list;
            foreach (object o in (object[])recs) {
                Dictionary<string, object> r = o as Dictionary<string, object>;
                if (r == null) continue;
                Recording rec = new Recording();
                rec.Id = Str(r, "id"); rec.Title = Str(r, "title"); rec.Disambiguation = Str(r, "disambiguation");
                double ms; if (double.TryParse(Str(r, "length"), NumberStyles.Float, CultureInfo.InvariantCulture, out ms)) rec.Seconds = ms / 1000.0;
                int sc; if (int.TryParse(Str(r, "score"), out sc)) rec.Score = sc;
                object ac;
                if (r.TryGetValue("artist-credit", out ac) && ac is object[]) {
                    StringBuilder sb = new StringBuilder();
                    foreach (object a in (object[])ac) { Dictionary<string, object> ad = a as Dictionary<string, object>; if (ad != null) sb.Append(Str(ad, "name")).Append(Str(ad, "joinphrase")); }
                    rec.Artist = sb.ToString();
                }
                object rels;
                if (r.TryGetValue("releases", out rels) && rels is object[]) {
                    string bestDate = "";
                    foreach (object x in (object[])rels) {
                        Dictionary<string, object> rd = x as Dictionary<string, object>;
                        if (rd == null) continue;
                        string date = Str(rd, "date");
                        if (rec.Release.Length == 0 || (date.Length >= 4 && (bestDate.Length < 4 || string.CompareOrdinal(date, bestDate) < 0))) {
                            if (date.Length >= 4 || rec.Release.Length == 0) { rec.Release = Str(rd, "title"); bestDate = date; }
                        }
                    }
                    int y; if (bestDate.Length >= 4 && int.TryParse(bestDate.Substring(0, 4), out y)) rec.YearNum = y;
                }
                string[] k = Detect.Kind(rec.Title + (rec.Disambiguation.Length > 0 ? " (" + rec.Disambiguation + ")" : ""), "", "");
                rec.Kind = k[0];
                list.Add(rec);
            }
            return list;
        }

        /// <summary>The recordings of this song by this artist that are longer than every copy you have
        /// (by 20 seconds or more), or that say they're a long version when their length isn't known. Longest first.</summary>
        public static List<Recording> Longer(IEnumerable<Recording> found, string artist, string song, double longestOwned) {
            string tk = Detect.TitleKey(song), ak = Detect.ArtistKey(artist);
            Dictionary<string, Recording> seen = new Dictionary<string, Recording>();
            foreach (Recording r in found) {
                if (Detect.TitleKey(r.Title) != tk) continue;
                string rak = Detect.ArtistKey(r.Artist);
                if (ak.Length > 0 && !(rak == ak || rak.Contains(ak) || ak.Contains(rak) && rak.Length > 0)) continue;
                bool longer = r.Seconds > 0 ? r.Seconds >= longestOwned + 20 : Kinds.IsLong(r.Kind);
                if (!longer) continue;
                string key = Detect.Fold(r.FullTitle) + "|" + Math.Round(r.Seconds / 3.0);
                Recording had;
                if (seen.TryGetValue(key, out had)) { if (had.YearNum == 0 || (r.YearNum > 0 && r.YearNum < had.YearNum)) seen[key] = r; continue; }
                seen[key] = r;
            }
            return seen.Values.OrderByDescending(x => x.Seconds).ThenBy(x => x.FullTitle).ToList();
        }
    }

    /// <summary>One song to look up, and what came back.</summary>
    public class OnlineItem {
        public string Key = "", Artist = "", Song = "", Json = "", Error = "";
        public double LongestOwned;
    }

    /// <summary>Asks MusicBrainz about songs in the background, no faster than one request a second.</summary>
    public class OnlineJob {
        public List<OnlineItem> Items = new List<OnlineItem>();
        public ConcurrentQueue<OnlineItem> Answers = new ConcurrentQueue<OnlineItem>();
        public string UserAgent = "";
        public volatile int Done;
        public volatile bool Cancel, Finished;
        static DateTime last = DateTime.MinValue;
        static readonly object gate = new object();

        public void Start() {
            Thread t = new Thread(Run);
            t.IsBackground = true;
            t.Start();
        }

        public static string Fetch(string url, string agent) {
            lock (gate) {
                double wait = 1100 - (DateTime.UtcNow - last).TotalMilliseconds;
                if (wait > 0) Thread.Sleep((int)wait);
                last = DateTime.UtcNow;
            }
            ServicePointManager.SecurityProtocol |= SecurityProtocolType.Tls12;
            HttpWebRequest req = (HttpWebRequest)WebRequest.Create(url);
            req.UserAgent = agent;
            req.Accept = "application/json";
            req.Timeout = 20000;
            req.AutomaticDecompression = DecompressionMethods.GZip | DecompressionMethods.Deflate;
            using (HttpWebResponse res = (HttpWebResponse)req.GetResponse())
            using (StreamReader sr = new StreamReader(res.GetResponseStream(), Encoding.UTF8)) {
                return sr.ReadToEnd();
            }
        }

        void Run() {
            try {
                foreach (OnlineItem it in Items) {
                    if (Cancel) break;
                    string url = MusicBrainz.SearchUrl(it.Artist, it.Song);
                    for (int attempt = 0; attempt < 3; attempt++) {
                        try { it.Json = Fetch(url, UserAgent); it.Error = ""; break; }
                        catch (WebException e) {
                            HttpWebResponse r = e.Response as HttpWebResponse;
                            it.Error = r != null ? ((int)r.StatusCode + " " + r.StatusDescription) : e.Message;
                            if (r != null && ((int)r.StatusCode == 503 || (int)r.StatusCode == 429)) { Thread.Sleep(2500); continue; }
                            break;
                        }
                        catch (Exception e) { it.Error = e.Message; break; }
                    }
                    Answers.Enqueue(it);
                    Done++;
                }
            } finally { Finished = true; }
        }
    }
}
'@
if (-not ('ExtMix.Library' -as [type])) {
    Add-Type -TypeDefinition $script:EngineSource -ReferencedAssemblies System.Web.Extensions
}


# ---------------------------------------------------------------------------
#  Small helpers
# ---------------------------------------------------------------------------
$script:Dot = [string][char]0x00B7

function Write-AppLog {
    param([string]$Message)
    try { Add-Content -LiteralPath $script:LogPath -Value ('{0}  {1}' -f (Get-Date).ToString('yyyy-MM-dd HH:mm:ss'), $Message) -Encoding UTF8 }
    catch { Write-Verbose "Couldn't write the log: $($_.Exception.Message)" }
}

function Get-AssetImage {
    <# A frozen image for a WPF Image or window Icon, or $null if the asset is missing. #>
    param([string]$Name)
    $path = Join-Path $script:AssetsDir $Name
    if (-not (Test-Path -LiteralPath $path)) { return $null }
    if ($Name -like '*.ico') { return [Windows.Media.Imaging.BitmapFrame]::Create((New-Object IO.MemoryStream (, [IO.File]::ReadAllBytes($path))), 'None', 'OnLoad') }   # every size of the .ico, so the taskbar and title bar get a sharp, full-size icon
    $img = New-Object Windows.Media.Imaging.BitmapImage
    $img.BeginInit()
    $img.StreamSource = New-Object IO.MemoryStream (, [IO.File]::ReadAllBytes($path))
    $img.CacheOption = 'OnLoad'
    $img.EndInit(); $img.Freeze()
    return $img
}

function Get-AppSetting {
    <# Settings from settings.json in the data folder, with the defaults for anything unset. #>
    $s = [ordered]@{
        Look          = 'System'   # Light, Dark or System (the same as Windows)
        Folders       = @()        # the music folders; none until you pick them
        IgnoredFiles  = @()        # files marked "Not a match": they count as ordinary versions
        IgnoredSongs  = @()        # songs hidden from "Radio edit only": @{ Key; Name }
        StrictRadio   = $false     # "Radio edit only" shows only songs with a radio edit, 7-inch or single version
        LastTab       = 'all'
        LastScan      = ''
        Window        = ''         # where the window was last: left,top,width,height,maximised
    }
    if (Test-Path -LiteralPath $script:SettingsPath) {
        try {
            $j = Get-Content -LiteralPath $script:SettingsPath -Raw -Encoding UTF8 | ConvertFrom-Json
            foreach ($p in $j.PSObject.Properties) {
                if (-not $s.Contains($p.Name)) { continue }
                switch ($p.Name) {
                    'Folders' { $s.Folders = @($p.Value | Where-Object { $_ } | ForEach-Object { [string]$_ }) }
                    'IgnoredFiles' { $s.IgnoredFiles = @($p.Value | Where-Object { $_ } | ForEach-Object { [string]$_ }) }
                    'IgnoredSongs' { $s.IgnoredSongs = @($p.Value | Where-Object { $_ -and $_.Key } | ForEach-Object { [pscustomobject]@{ Key = [string]$_.Key; Name = [string]$_.Name } }) }
                    'StrictRadio' { $s.StrictRadio = [bool]$p.Value }
                    default { $s[$p.Name] = [string]$p.Value }
                }
            }
        } catch { Write-AppLog "settings.json couldn't be read: $($_.Exception.Message)" }
    }
    return $s
}

function Save-AppSetting {
    try {
        ConvertTo-Json -InputObject ([pscustomobject]$script:Settings) -Depth 4 | Set-Content -LiteralPath $script:SettingsPath -Encoding UTF8
    } catch { Write-AppLog "settings.json couldn't be saved: $($_.Exception.Message)" }
}

function Get-Plural([int]$Count, [string]$One, [string]$Many) {
    if ($Count -eq 1) { return "1 $One" }
    return ('{0:N0} {1}' -f $Count, $Many)
}

# ---------------------------------------------------------------------------
#  Look: Light, Dark or System (follow Windows, the default), used from the next start.
#  The colour is $script:AccentColour at the top; there is no colour setting.
# ---------------------------------------------------------------------------
$script:Settings = Get-AppSetting
function Test-DarkLook {
    switch ($script:Settings.Look) {
        'Dark' { return $true }
        'Light' { return $false }
        default {
            try { return ([int](Get-ItemProperty 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Themes\Personalize' -Name AppsUseLightTheme -ErrorAction Stop).AppsUseLightTheme -eq 0) }
            catch { return $false }   # no Windows look setting to read: use the light look
        }
    }
}
$script:Dark = Test-DarkLook
if ($env:EMF_LOOK -eq 'Dark') { $script:Dark = $true } elseif ($env:EMF_LOOK -eq 'Light') { $script:Dark = $false }   # only for screenshots
function Get-Mix([string]$A, [string]$B, [double]$Part) {
    <# Colour A mixed with colour B: Part 0 is all B, 1 is all A. #>
    $ca = [Windows.Media.ColorConverter]::ConvertFromString($A); $cb = [Windows.Media.ColorConverter]::ConvertFromString($B)
    $m = { param($x, $y) [byte][Math]::Round($x * $Part + $y * (1 - $Part)) }
    return '#{0:X2}{1:X2}{2:X2}' -f (& $m $ca.R $cb.R), (& $m $ca.G $cb.G), (& $m $ca.B $cb.B)
}
$tint = if ($script:Dark) {
    @{ Accent = '#5FD4CB'; Select = (Get-Mix $script:AccentColour '#0F1617' 0.46); Hover = (Get-Mix $script:AccentColour '#0F1617' 0.16); Band = (Get-Mix $script:AccentColour '#0F1617' 0.06) }
} else {
    @{ Accent = $script:FillColour; Select = (Get-Mix $script:AccentColour '#FFFFFF' 0.32); Hover = (Get-Mix $script:AccentColour '#FFFFFF' 0.08); Band = (Get-Mix $script:AccentColour '#FFFFFF' 0.04) }
}
$script:Palette = if ($script:Dark) {
    @{ Page = '#0F1617'; Card = '#172122'; Line = '#2A3739'; ScrollThumb = '#2A3739'; Ink = '#F2F4F5'; Soft = '#C8CDD2'; AccentInk = '#FFFFFF'
       Field = '#0C1213'; Good = '#5CC79A'; Warn = '#E8A93E'; Bad = '#F07178' }
} else {
    @{ Page = '#EFF6F5'; Card = '#FFFFFF'; Line = '#D0E1DF'; ScrollThumb = '#828D90'; Ink = '#101A19'; Soft = '#4A5056'; AccentInk = '#FFFFFF'
       Field = '#FFFFFF'; Good = '#1F7A4D'; Warn = '#9A5B00'; Bad = '#B3261E' }
}
foreach ($k in $tint.Keys) { $script:Palette[$k] = $tint[$k] }
$script:Palette['Fill'] = $script:FillColour   # buttons, ticks and marks: white text on it stays readable in both looks
$script:BrushConv = New-Object Windows.Media.BrushConverter
function Get-Brush([string]$Key) { return $script:BrushConv.ConvertFromString($script:Palette[$Key]) }

# The version pills: one colour per kind, deep enough for white text in both looks.
$kindColours = @{ extended = $script:FillColour; '12inch' = '#6A3FC1'; maxi = '#4152B8'; club = '#B23C79'; longer = '#2F6F8F'
                  remix = '#B4521A'; dub = '#4C7330'; instrumental = '#2D6DA3'; radio = '#7A6248'; standard = '#5E6B6C' }
foreach ($k in $kindColours.Keys) { [ExtMix.Kinds]::SetColour($k, $kindColours[$k]) }

function Set-TitleBar([Windows.Window]$Window) {
    <# A dark title bar in the dark look (Windows 10 20H1 and later; older Windows ignores it). #>
    if (-not $script:Dark) { return }
    try {
        if (-not ('EmfDwm' -as [type])) { Add-Type -Namespace '' -Name 'EmfDwm' -MemberDefinition '[DllImport("dwmapi.dll")] public static extern int DwmSetWindowAttribute(System.IntPtr h, int a, ref int v, int s);' }
        $h = (New-Object Windows.Interop.WindowInteropHelper $Window).EnsureHandle()
        $on = 1; [void][EmfDwm]::DwmSetWindowAttribute($h, 20, [ref]$on, 4)
    } catch { Write-Verbose 'no dark title bar' }
}

function Expand-Xaml([string]$Xaml) {
    <# Puts the look's colours into a window's XAML ({Page}, {Ink} ...) and the shared styles in place of STYLES. #>
    $Xaml = $Xaml.Replace('STYLES', $script:Styles)
    foreach ($k in $script:Palette.Keys) { $Xaml = $Xaml.Replace("{$k}", $script:Palette[$k]) }
    return $Xaml
}

function New-XamlWindow {
    param([Parameter(Mandatory)][string]$Xaml, [Windows.Window]$Owner)
    $w = [Windows.Markup.XamlReader]::Load((New-Object System.Xml.XmlNodeReader ([xml](Expand-Xaml $Xaml))))
    if ($Owner) { $w.Owner = $Owner; $w.Icon = $Owner.Icon }
    elseif ($script:AppIcon) { $w.Icon = $script:AppIcon }
    $w.Add_SourceInitialized({ Set-TitleBar $this })
    return $w
}
$script:AppIcon = Get-AssetImage 'Extended-Mix-Finder.ico'

# Shared styles: rounded buttons, slim scroll bars (as the Home Launcher's), text boxes, tick boxes,
# round choice buttons, the tab pills, list rows, menus, progress bars and the song table.
$script:Styles = @'
    <Style TargetType="Button">
      <Setter Property="Foreground" Value="{Ink}"/><Setter Property="Background" Value="{Card}"/><Setter Property="BorderBrush" Value="{Line}"/>
      <Setter Property="Padding" Value="14,6"/><Setter Property="Margin" Value="0,0,8,0"/><Setter Property="Cursor" Value="Hand"/>
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="Button">
        <Border x:Name="B" Background="{TemplateBinding Background}" BorderBrush="{TemplateBinding BorderBrush}" BorderThickness="1" CornerRadius="6" Padding="{TemplateBinding Padding}" RenderTransformOrigin="0.5,0.5">
          <ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/></Border>
        <ControlTemplate.Triggers>
          <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="B" Property="Background" Value="{Hover}"/></Trigger>
          <Trigger Property="IsPressed" Value="True">
            <Setter TargetName="B" Property="Background" Value="{Select}"/><Setter TargetName="B" Property="BorderBrush" Value="{Accent}"/>
            <Setter TargetName="B" Property="RenderTransform"><Setter.Value><ScaleTransform ScaleX="0.96" ScaleY="0.96"/></Setter.Value></Setter>
          </Trigger>
          <Trigger Property="IsEnabled" Value="False"><Setter TargetName="B" Property="Opacity" Value="0.5"/></Trigger>
        </ControlTemplate.Triggers></ControlTemplate></Setter.Value></Setter>
    </Style>
    <Style x:Key="Accent" TargetType="Button" BasedOn="{StaticResource {x:Type Button}}">
      <Setter Property="Background" Value="{Fill}"/><Setter Property="Foreground" Value="{AccentInk}"/><Setter Property="BorderBrush" Value="{Fill}"/><Setter Property="FontWeight" Value="SemiBold"/>
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="Button">
        <Border x:Name="B" Background="{TemplateBinding Background}" BorderThickness="0" CornerRadius="6" Padding="{TemplateBinding Padding}" RenderTransformOrigin="0.5,0.5">
          <ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/></Border>
        <ControlTemplate.Triggers>
          <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="B" Property="Opacity" Value="0.88"/></Trigger>
          <Trigger Property="IsPressed" Value="True">
            <Setter TargetName="B" Property="Opacity" Value="0.7"/>
            <Setter TargetName="B" Property="RenderTransform"><Setter.Value><ScaleTransform ScaleX="0.96" ScaleY="0.96"/></Setter.Value></Setter>
          </Trigger>
          <Trigger Property="IsEnabled" Value="False"><Setter TargetName="B" Property="Opacity" Value="0.45"/></Trigger>
        </ControlTemplate.Triggers></ControlTemplate></Setter.Value></Setter>
    </Style>
    <Style x:Key="Small" TargetType="Button" BasedOn="{StaticResource {x:Type Button}}">
      <Setter Property="Padding" Value="10,4"/><Setter Property="Margin" Value="0,0,6,0"/><Setter Property="FontSize" Value="13"/>
    </Style>
    <Style x:Key="BuThumb" TargetType="Thumb">
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="Thumb">
        <Border x:Name="T" CornerRadius="4" Background="{ScrollThumb}"/>
        <ControlTemplate.Triggers>
          <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="T" Property="Background" Value="{Soft}"/></Trigger>
          <Trigger Property="IsDragging" Value="True"><Setter TargetName="T" Property="Background" Value="{Accent}"/></Trigger>
        </ControlTemplate.Triggers>
      </ControlTemplate></Setter.Value></Setter>
    </Style>
    <Style x:Key="BuPage" TargetType="RepeatButton">
      <Setter Property="Focusable" Value="False"/><Setter Property="IsTabStop" Value="False"/>
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="RepeatButton"><Border Background="Transparent"/></ControlTemplate></Setter.Value></Setter>
    </Style>
    <Style TargetType="ScrollBar">
      <Setter Property="Background" Value="Transparent"/>
      <Style.Triggers>
        <Trigger Property="Orientation" Value="Vertical">
          <Setter Property="Width" Value="12"/><Setter Property="MinWidth" Value="12"/>
          <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="ScrollBar">
            <Grid Background="Transparent">
              <Track x:Name="PART_Track" IsDirectionReversed="True" Width="6" HorizontalAlignment="Center" Margin="0,3">
                <Track.DecreaseRepeatButton><RepeatButton Style="{StaticResource BuPage}" Command="ScrollBar.PageUpCommand"/></Track.DecreaseRepeatButton>
                <Track.Thumb><Thumb Style="{StaticResource BuThumb}"/></Track.Thumb>
                <Track.IncreaseRepeatButton><RepeatButton Style="{StaticResource BuPage}" Command="ScrollBar.PageDownCommand"/></Track.IncreaseRepeatButton>
              </Track>
            </Grid>
            <ControlTemplate.Triggers><Trigger Property="IsMouseOver" Value="True"><Setter TargetName="PART_Track" Property="Width" Value="9"/></Trigger></ControlTemplate.Triggers>
          </ControlTemplate></Setter.Value></Setter>
        </Trigger>
        <Trigger Property="Orientation" Value="Horizontal">
          <Setter Property="Height" Value="12"/><Setter Property="MinHeight" Value="12"/>
          <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="ScrollBar">
            <Grid Background="Transparent">
              <Track x:Name="PART_Track" Height="6" VerticalAlignment="Center" Margin="3,0">
                <Track.DecreaseRepeatButton><RepeatButton Style="{StaticResource BuPage}" Command="ScrollBar.PageLeftCommand"/></Track.DecreaseRepeatButton>
                <Track.Thumb><Thumb Style="{StaticResource BuThumb}"/></Track.Thumb>
                <Track.IncreaseRepeatButton><RepeatButton Style="{StaticResource BuPage}" Command="ScrollBar.PageRightCommand"/></Track.IncreaseRepeatButton>
              </Track>
            </Grid>
            <ControlTemplate.Triggers><Trigger Property="IsMouseOver" Value="True"><Setter TargetName="PART_Track" Property="Height" Value="9"/></Trigger></ControlTemplate.Triggers>
          </ControlTemplate></Setter.Value></Setter>
        </Trigger>
      </Style.Triggers>
    </Style>
    <Style TargetType="ProgressBar">
      <Setter Property="Height" Value="4"/><Setter Property="Minimum" Value="0"/><Setter Property="Maximum" Value="100"/>
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="ProgressBar">
        <Grid>
          <Border x:Name="PART_Track" CornerRadius="2" Background="{Line}"/>
          <Border x:Name="PART_Indicator" CornerRadius="2" Background="{Accent}" HorizontalAlignment="Left"/>
        </Grid>
      </ControlTemplate></Setter.Value></Setter>
    </Style>
    <Style TargetType="TextBox">
      <Setter Property="Background" Value="{Field}"/><Setter Property="Foreground" Value="{Ink}"/><Setter Property="BorderBrush" Value="{Line}"/>
      <Setter Property="CaretBrush" Value="{Ink}"/><Setter Property="Padding" Value="8,0"/><Setter Property="VerticalContentAlignment" Value="Center"/>
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="TextBox">
        <Border x:Name="B" Background="{TemplateBinding Background}" BorderBrush="{TemplateBinding BorderBrush}" BorderThickness="1" CornerRadius="6">
          <ScrollViewer x:Name="PART_ContentHost" Margin="{TemplateBinding Padding}" VerticalAlignment="{TemplateBinding VerticalContentAlignment}"/></Border>
        <ControlTemplate.Triggers>
          <Trigger Property="IsKeyboardFocused" Value="True"><Setter TargetName="B" Property="BorderBrush" Value="{Accent}"/></Trigger>
          <Trigger Property="IsEnabled" Value="False"><Setter TargetName="B" Property="Opacity" Value="0.5"/></Trigger>
        </ControlTemplate.Triggers></ControlTemplate></Setter.Value></Setter>
    </Style>
    <Style TargetType="ListBox"><Setter Property="Foreground" Value="{Ink}"/></Style>
    <Style TargetType="ListBoxItem">
      <Setter Property="Padding" Value="0"/><Setter Property="HorizontalContentAlignment" Value="Stretch"/><Setter Property="Foreground" Value="{Ink}"/><Setter Property="Cursor" Value="Hand"/>
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="ListBoxItem">
        <Border x:Name="B" Background="Transparent" Padding="10,7" CornerRadius="6" Margin="0,0,0,2"><ContentPresenter/></Border>
        <ControlTemplate.Triggers>
          <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="B" Property="Background" Value="{Hover}"/></Trigger>
          <Trigger Property="IsSelected" Value="True"><Setter TargetName="B" Property="Background" Value="{Select}"/></Trigger>
        </ControlTemplate.Triggers></ControlTemplate></Setter.Value></Setter>
    </Style>
    <Style TargetType="RadioButton">
      <Setter Property="Foreground" Value="{Ink}"/><Setter Property="Margin" Value="0,8,0,0"/><Setter Property="Cursor" Value="Hand"/>
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="RadioButton">
        <StackPanel Orientation="Horizontal" Background="Transparent">
          <Border x:Name="Ring" Width="18" Height="18" CornerRadius="9" Background="{Field}" BorderBrush="{Line}" BorderThickness="1" VerticalAlignment="Center">
            <Ellipse x:Name="Dot" Width="8" Height="8" Fill="{AccentInk}" Visibility="Collapsed"/>
          </Border>
          <ContentPresenter Margin="10,0,0,0" VerticalAlignment="Center" TextElement.Foreground="{TemplateBinding Foreground}"/>
        </StackPanel>
        <ControlTemplate.Triggers>
          <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="Ring" Property="BorderBrush" Value="{Accent}"/></Trigger>
          <Trigger Property="IsChecked" Value="True">
            <Setter TargetName="Ring" Property="Background" Value="{Fill}"/><Setter TargetName="Ring" Property="BorderBrush" Value="{Fill}"/>
            <Setter TargetName="Dot" Property="Visibility" Value="Visible"/>
          </Trigger>
        </ControlTemplate.Triggers></ControlTemplate></Setter.Value></Setter>
    </Style>
    <Style x:Key="TabPill" TargetType="RadioButton">
      <Setter Property="Foreground" Value="{Ink}"/><Setter Property="Margin" Value="0,0,6,0"/><Setter Property="Cursor" Value="Hand"/><Setter Property="GroupName" Value="Tabs"/>
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="RadioButton">
        <Border x:Name="B" Background="{Card}" BorderBrush="{Line}" BorderThickness="1" CornerRadius="17" Padding="14,7">
          <ContentPresenter VerticalAlignment="Center" TextElement.Foreground="{TemplateBinding Foreground}"/></Border>
        <ControlTemplate.Triggers>
          <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="B" Property="Background" Value="{Hover}"/></Trigger>
          <Trigger Property="IsChecked" Value="True">
            <Setter TargetName="B" Property="Background" Value="{Fill}"/><Setter TargetName="B" Property="BorderBrush" Value="{Fill}"/>
            <Setter Property="Foreground" Value="{AccentInk}"/><Setter Property="FontWeight" Value="SemiBold"/>
          </Trigger>
        </ControlTemplate.Triggers></ControlTemplate></Setter.Value></Setter>
    </Style>
    <Style TargetType="CheckBox">
      <Setter Property="Foreground" Value="{Ink}"/><Setter Property="Cursor" Value="Hand"/>
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="CheckBox">
        <StackPanel Orientation="Horizontal" Background="Transparent">
          <Border x:Name="Box" Width="18" Height="18" CornerRadius="4" Background="{Field}" BorderBrush="{Line}" BorderThickness="1" VerticalAlignment="Center">
            <TextBlock x:Name="Tick" Text="&#xE73E;" FontFamily="Segoe MDL2 Assets" FontSize="11" Foreground="{AccentInk}" HorizontalAlignment="Center" VerticalAlignment="Center" Visibility="Collapsed"/>
          </Border>
          <ContentPresenter Margin="10,0,0,0" VerticalAlignment="Center" TextElement.Foreground="{TemplateBinding Foreground}"/>
        </StackPanel>
        <ControlTemplate.Triggers>
          <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="Box" Property="BorderBrush" Value="{Accent}"/></Trigger>
          <Trigger Property="IsChecked" Value="True">
            <Setter TargetName="Box" Property="Background" Value="{Fill}"/><Setter TargetName="Box" Property="BorderBrush" Value="{Fill}"/>
            <Setter TargetName="Tick" Property="Visibility" Value="Visible"/>
          </Trigger>
        </ControlTemplate.Triggers></ControlTemplate></Setter.Value></Setter>
    </Style>
    <Style TargetType="ContextMenu">
      <Setter Property="Background" Value="{Card}"/><Setter Property="Foreground" Value="{Ink}"/><Setter Property="BorderBrush" Value="{Line}"/>
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="ContextMenu">
        <Border Background="{Card}" BorderBrush="{Line}" BorderThickness="1" CornerRadius="6" Padding="4"><StackPanel IsItemsHost="True"/></Border>
      </ControlTemplate></Setter.Value></Setter>
    </Style>
    <Style TargetType="MenuItem">
      <Setter Property="Foreground" Value="{Ink}"/><Setter Property="Cursor" Value="Hand"/>
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="MenuItem">
        <Border x:Name="Bd" Background="Transparent" CornerRadius="4" Padding="12,6"><ContentPresenter ContentSource="Header"/></Border>
        <ControlTemplate.Triggers>
          <Trigger Property="IsHighlighted" Value="True"><Setter TargetName="Bd" Property="Background" Value="{Hover}"/></Trigger>
          <Trigger Property="IsEnabled" Value="False"><Setter TargetName="Bd" Property="Opacity" Value="0.45"/></Trigger>
        </ControlTemplate.Triggers>
      </ControlTemplate></Setter.Value></Setter>
    </Style>
    <Style TargetType="Separator">
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="Separator"><Border Height="1" Background="{Line}" Margin="6,4"/></ControlTemplate></Setter.Value></Setter>
    </Style>
    <Style x:Key="Card" TargetType="Border">
      <Setter Property="Background" Value="{Card}"/><Setter Property="BorderBrush" Value="{Line}"/><Setter Property="BorderThickness" Value="1"/><Setter Property="CornerRadius" Value="8"/>
    </Style>
    <Style x:Key="Section" TargetType="TextBlock">
      <Setter Property="FontSize" Value="13"/><Setter Property="FontWeight" Value="SemiBold"/><Setter Property="Foreground" Value="{Accent}"/><Setter Property="Margin" Value="0,18,0,6"/>
    </Style>
    <Style x:Key="IconText" TargetType="TextBlock">
      <Setter Property="FontFamily" Value="Segoe MDL2 Assets"/><Setter Property="FontSize" Value="13"/><Setter Property="VerticalAlignment" Value="Center"/><Setter Property="Margin" Value="0,1,8,0"/>
    </Style>
    <Style TargetType="ToolTip">
      <Setter Property="Background" Value="{Card}"/><Setter Property="Foreground" Value="{Ink}"/><Setter Property="BorderBrush" Value="{Line}"/>
    </Style>
    <Style x:Key="Pill" TargetType="Border">
      <Setter Property="CornerRadius" Value="10"/><Setter Property="Padding" Value="9,2,9,3"/><Setter Property="HorizontalAlignment" Value="Left"/><Setter Property="VerticalAlignment" Value="Center"/>
    </Style>
    <Style x:Key="PillText" TargetType="TextBlock">
      <Setter Property="Foreground" Value="#FFFFFF"/><Setter Property="FontSize" Value="12"/><Setter Property="FontWeight" Value="Bold"/>
    </Style>
'@

#region MESSAGES
# ---------------------------------------------------------------------------
#  Messages and questions in the app's own look (not Windows' grey MessageBox)
# ---------------------------------------------------------------------------
$script:MessageXaml = @'
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        SizeToContent="Height" Width="580" ResizeMode="NoResize" ShowInTaskbar="False" WindowStartupLocation="CenterOwner"
        FontFamily="Segoe UI" FontSize="14" Background="{Card}" Foreground="{Ink}">
  <Window.Resources>
STYLES
  </Window.Resources>
  <StackPanel Margin="22,18,22,16">
    <TextBlock x:Name="MsgText" TextWrapping="Wrap" LineHeight="21"/>
    <StackPanel Orientation="Horizontal" HorizontalAlignment="Right" Margin="0,18,0,0">
      <Button x:Name="MsgYes" Style="{StaticResource Accent}" MinWidth="84" IsDefault="True"/>
      <Button x:Name="MsgNo" MinWidth="84" Margin="0" IsCancel="True"/>
    </StackPanel>
  </StackPanel>
</Window>
'@

function Show-AppMessage {
    <# A message, or a question (with -NoText: $true for the first button). #>
    param([Parameter(Mandatory)][string]$Text, [string]$Title = $script:AppName, [string]$YesText = 'OK', [string]$NoText,
          [Windows.Window]$Owner = $script:Window)
    $w = New-XamlWindow $script:MessageXaml $Owner
    if (-not $Owner) { $w.WindowStartupLocation = 'CenterScreen' }
    $w.Title = $Title
    $w.FindName('MsgText').Text = $Text
    $yes = $w.FindName('MsgYes'); $no = $w.FindName('MsgNo')
    $yes.Content = $YesText
    if ($NoText) { $no.Content = $NoText } else { $no.Visibility = 'Collapsed'; $yes.Margin = '0'; $yes.IsCancel = $true }
    $script:MsgAnswer = $false
    $yes.Add_Click({ $script:MsgAnswer = $true; [Windows.Window]::GetWindow($this).Close() })
    $no.Add_Click({ [Windows.Window]::GetWindow($this).Close() })
    [void]$w.ShowDialog()
    return $script:MsgAnswer
}
#endregion MESSAGES

#region ABOUT-BOX
# ---------------------------------------------------------------------------
#  About box (house style): logo, name, version, the one-line description,
#  the copyright and MIT licence, the repo link and where settings live.
# ---------------------------------------------------------------------------
$script:AboutXaml = @'
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        SizeToContent="WidthAndHeight" ResizeMode="NoResize" ShowInTaskbar="False" WindowStartupLocation="CenterOwner"
        FontFamily="Segoe UI" FontSize="13" Background="{Card}" Foreground="{Ink}">
  <Window.Resources>
STYLES
  </Window.Resources>
  <StackPanel Margin="24" MaxWidth="600">
    <StackPanel Orientation="Horizontal">
      <Image x:Name="AboutLogo" Width="64" Height="64" Margin="0,0,16,0" RenderOptions.BitmapScalingMode="HighQuality"/>
      <StackPanel VerticalAlignment="Center">
        <TextBlock x:Name="AboutName" FontSize="20" FontWeight="SemiBold" TextWrapping="Wrap"/>
        <TextBlock x:Name="AboutVersion" Foreground="{Soft}"/>
      </StackPanel>
    </StackPanel>
    <TextBlock x:Name="AboutDescription" TextWrapping="Wrap" Margin="0,14,0,0"/>
    <TextBlock x:Name="AboutWhat" TextWrapping="Wrap" Margin="0,10,0,0"/>
    <TextBlock x:Name="AboutData" TextWrapping="Wrap" Margin="0,10,0,0" Foreground="{Soft}"/>
    <TextBlock Margin="0,10,0,0"><Hyperlink x:Name="AboutRepo" Foreground="{Accent}"><Run x:Name="AboutRepoText"/></Hyperlink></TextBlock>
    <TextBlock x:Name="AboutCopyright" Margin="0,4,0,0" Foreground="{Soft}"/>
    <Button x:Name="AboutClose" Content="Close" HorizontalAlignment="Right" MinWidth="80" Margin="0,16,0,0" IsDefault="True" IsCancel="True"/>
  </StackPanel>
</Window>
'@

function Show-About {
    param([Windows.Window]$Owner)
    $w = New-XamlWindow $script:AboutXaml $Owner
    $w.Title = "About $script:AppName"
    $w.FindName('AboutLogo').Source       = Get-AssetImage 'Extended-Mix-Finder.png'
    $w.FindName('AboutName').Text         = $script:AppName
    $w.FindName('AboutVersion').Text      = "Version $script:AppVersion"
    $w.FindName('AboutDescription').Text  = "$script:Description."
    $w.FindName('AboutWhat').Text         = 'It reads the tags of the music in the folders you pick, works out which version each file is (extended, 12-inch, maxi, club mix, remix, dub, instrumental or radio edit) and groups every version of the same song by the same artist. Radio edit only shows the songs you only have a short version of; Check online asks MusicBrainz which longer versions were released.'
    $w.FindName('AboutData').Text         = "Your settings and online results: $script:DataDir`nWhat was read from your music (a cache, safe to delete): $script:LocalDir`nIt only uses the internet when you click Check online (MusicBrainz, free). Your music files are never changed."
    $w.FindName('AboutRepoText').Text     = $script:RepoUrl
    $w.FindName('AboutRepo').NavigateUri  = [Uri]$script:RepoUrl
    $w.FindName('AboutRepo').Add_RequestNavigate({ param($s, $e) Start-Process $e.Uri.AbsoluteUri; $e.Handled = $true })
    $w.FindName('AboutCopyright').Text    = "$script:Copyright  $script:Dot  MIT licence"
    $w.FindName('AboutClose').Add_Click({ [Windows.Window]::GetWindow($this).Close() })
    [void]$w.ShowDialog()
}
#endregion ABOUT-BOX

# ---------------------------------------------------------------------------
#  Help
# ---------------------------------------------------------------------------
$script:HelpText = @'
=== Getting started
## What it does
Extended & 12-inch Mix Finder looks through your music for the longer and special versions of songs: extended versions, 12-inch mixes, maxi-single versions, club mixes, remixes, dubs and instrumentals.
It puts every version of the same song by the same artist together, and shows you the songs you only have a short version of, so you know which ones to look out for. Your music files are never changed, moved or deleted.
## First time
1. Click Music folders... and add the folders your music is in (Add folder... opens Windows' own folder picker). Remove folder takes one off the list; nothing on your PC is touched.
2. Click Scan my music. It reads every MP3, FLAC, M4A, WAV and OGG file in those folders and the folders inside them. A big collection takes a while the first time; Cancel stops it.
3. Click the tabs to see what was found.
## Scanning again
The next scan is much quicker: only new and changed files are read again, the rest come from what was read last time. When you start the app, what was found last time is shown straight away; scan again after adding music.

=== How versions are found
## Reading your files
It reads each file's title, artist, album, year and length from its tags (with Windows' own tag reader; OGG files with its own). Files with no tags use the file name, such as "Artist - Title (12'' Mix).mp3", or the Artist\Album\ folders.
## The version words
It looks for version words in the brackets of the title and the file name, and after a " - " in the title, so a song called "Club Tropicana" or "Radio Ga Ga" isn't mistaken for a club mix or a radio edit:
- Extended: extended version, extended mix, long version, full length, disco mix.
- 12-inch: 12", 12'', 12 inch, 12-inch, 12in, twelve inch.
- Maxi: maxi version, maxi-single.
- Club mix: club mix, club version, dance mix.
- Remix: remix, a named mix or edit such as "(Shep Pettibone Mix)", re-edit, rework, megamix.
- Dub and Instrumental: dub, instrumental, backing track.
- Radio edit: radio edit, radio version, single version, single edit, 7", 7 inch, short version, or just "(Edit)".
- Standard: anything else (remastered, live, album version, "Original Mix" and so on).
## Albums and longer files
- An album named like a 12-inch or extended collection ("12'' Mixes", "Extended Versions", "Maxi-Single") counts too, when the title itself says nothing.
- Longer: a file with no version words that is much longer than your shortest copy of the same song (a minute or more, or a quarter longer) is marked Longer, as it's probably a longer version.
- The version pills are coloured by kind; point at one to see the words that gave it away.
## Which files are the same song
Two files are the same song when the artist and the song name match once brackets, "feat." guests, remaster notes and version words are left out, letters are made lower case, accents dropped, "&" read as "and" and a leading "The" ignored. So "Relax (New York Mix)" and "Relax - 12'' Version" by Frankie Goes To Hollywood go together.

=== The list
## The tabs
- All: every music file found.
- Extended: extended versions and the Longer ones.
- 12-inch: 12-inch and maxi versions.
- Remix: remixes and club mixes.
- Dub & Instrumental: dubs and instrumentals.
- Radio edit only: songs that have no extended, 12-inch, maxi, club or Longer version in your music, so you only have a short one (a radio edit, 7-inch, single or ordinary version). Tick "Only songs with a radio edit, 7-inch or single version" to narrow it to songs where one of your copies is named that way.
## Finding and sorting
- The number on each tab is how many files it shows.
- Type in the search box to find songs by title, artist, album or file name (every word must match); Clear (or Esc) empties it.
- Click a column heading to sort by it; click again to reverse.
## The details on the right
Click a song to see every version of it you have, longest first, with its length, album and year. Double-click a version there to play it. Below that are the longer versions found online, if you've checked.
## Play, Open folder and the right-click menu
- Play (or double-click, or Enter) plays the file in your usual music player. Open folder opens its folder in File Explorer with the file picked out.
- Right-click a song for Play, Open folder, Copy name (copies "Artist - Title"), Check online for longer versions (the same as Check online) and Not a match.
## Not a match
- On the version tabs, it means the file isn't really the version it was taken for, so it counts as an ordinary version from then on.
- On Radio edit only, it hides the song from that tab (for songs you don't want a longer version of).
- Both are remembered; Settings lists them, and Put back undoes them.

=== Check online
## Longer versions on MusicBrainz
Check online asks MusicBrainz (musicbrainz.org, a free music encyclopedia) which recordings of the chosen song exist, and lists those at least 20 seconds longer than your longest copy, or named as a long version when their length isn't known, with the release they came out on and the year.
## Checking a whole tab
On Radio edit only, Check all online checks every song on the tab in turn: MusicBrainz allows one question a second, so a long list takes a while; you're told roughly how long first, and Cancel stops it. Songs checked in the last 30 days are skipped.
## The results
- Results are kept, so they're there next time. The Online column says how many longer versions were found.
- Look on MusicBrainz opens the same search on the MusicBrainz website.
- Only the song name and artist are sent; nothing else leaves your PC, and nothing is sent unless you click Check online.

=== More
## Export
Export... saves what this tab is showing, or everything found, in one of two ways. Its menu has This tab as a spreadsheet (CSV), Everything as a spreadsheet (CSV), This tab as a web page (HTML) and Everything as a web page (HTML):
- As a spreadsheet (CSV): the song, artist, year, version, length, album, file, folder and the online result, one row per file.
- As a web page (HTML): one file that opens in any web browser, with every version grouped under its song, coloured version labels and counts of each kind. It has its own search box, you can click a column heading to sort, and clicking a row highlights it. It prints neatly too, and follows your browser's light or dark look. Folder paths are left out, so it's safe to share. After saving, you can open it straight away.
## Keyboard
- F1: this Help.
- Ctrl+F: the search box. Esc in the search box: clear it.
- Enter: play the chosen song.
## Settings
- The look (Light, Dark or the same as Windows, used from the next start).
- The files you marked Not a match and the songs hidden from Radio edit only (pick one and click Put back, or Put all back).
- Forget the online results, and Forget what was read (the next scan reads every file again).
- Settings stays open after Save; Close shuts it.
## Where things are kept
Your settings (music folders, window size and place, Not a match choices) and the online results are kept in %APPDATA%\Extended & 12-inch Mix Finder (settings.json and online.json). What was read from your music is kept in %LOCALAPPDATA%\Extended & 12-inch Mix Finder (music-cache.txt): it's only a cache, made again if you delete it. About shows the full paths.
'@

function Show-Help {
    <# Help, one page per topic (buttons along the top). -Topic opens a page, such as More. #>
    param([string]$Topic = 'Getting started', $Owner = $script:Window)
    $x = @'
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        Width="1100" Height="880" ShowInTaskbar="False" WindowStartupLocation="CenterOwner"
        FontFamily="Segoe UI" FontSize="14.5" Background="{Card}" Foreground="{Ink}">
  <Window.Resources>
STYLES
  </Window.Resources>
  <DockPanel Margin="24,18,24,16">
    <WrapPanel x:Name="HelpTabs" DockPanel.Dock="Top" Margin="0,0,0,14"/>
    <Button x:Name="HelpClose" DockPanel.Dock="Bottom" Content="Close" HorizontalAlignment="Right" MinWidth="80" Margin="0,14,0,0" IsCancel="True" IsDefault="True"/>
    <Border BorderBrush="{Line}" BorderThickness="0,1,0,0" Padding="0,10,0,0">
      <ScrollViewer x:Name="HelpScroll" VerticalScrollBarVisibility="Auto"><StackPanel x:Name="HelpHost" Margin="0,0,14,0" MaxWidth="880" HorizontalAlignment="Left"/></ScrollViewer>
    </Border>
  </DockPanel>
</Window>
'@
    $w = New-XamlWindow $x $Owner
    $w.Title = "$script:AppName Help"
    $pages = [ordered]@{}
    $name = ''
    foreach ($line in ($script:HelpText -split "`r?`n")) {
        if ($line -match '^=== (.+)$') { $name = $Matches[1]; $pages[$name] = New-Object System.Collections.Generic.List[string]; continue }
        if ($name) { $pages[$name].Add($line) }
    }
    $state = @{ Window = $w; Pages = $pages; Host = $w.FindName('HelpHost'); Scroll = $w.FindName('HelpScroll'); Tabs = $w.FindName('HelpTabs'); Buttons = @{} }
    $state.Show = {
        param($st, [string]$Page)
        $hostPanel = $st.Host
        $hostPanel.Children.Clear()
        foreach ($k in $st.Buttons.Keys) {
            $b = $st.Buttons[$k]
            if ($k -eq $Page) { $b.Style = $st.Window.FindResource('Accent') } else { $b.ClearValue([Windows.FrameworkElement]::StyleProperty) }
        }
        $title = New-Object Windows.Controls.TextBlock
        $title.Text = $Page; $title.FontSize = 22; $title.FontWeight = 'SemiBold'; $title.Margin = '0,0,0,4'
        [void]$hostPanel.Children.Add($title)
        foreach ($line in $st.Pages[$Page]) {
            if (-not $line.Trim()) { continue }
            $tb = New-Object Windows.Controls.TextBlock
            $tb.TextWrapping = 'Wrap'; $tb.LineHeight = 22
            if ($line -match '^## (.+)$') {
                $tb.Text = $Matches[1]; $tb.FontWeight = 'SemiBold'; $tb.FontSize = 16; $tb.Foreground = Get-Brush 'Accent'; $tb.Margin = '0,16,0,6'
                [void]$hostPanel.Children.Add($tb); continue
            }
            $mark = ''
            if ($line -match '^(\d+)\. (.+)$') { $mark = "$($Matches[1])."; $line = $Matches[2] }
            elseif ($line -match '^- (.+)$') { $mark = [string][char]0x2022; $line = $Matches[1] }
            if ($mark) {
                $row = New-Object Windows.Controls.DockPanel
                $row.Margin = '6,2,0,4'
                $m = New-Object Windows.Controls.TextBlock
                $m.Text = $mark; $m.Width = 26; $m.Foreground = Get-Brush 'Accent'; $m.FontWeight = 'SemiBold'; $m.LineHeight = 22
                [Windows.Controls.DockPanel]::SetDock($m, 'Left')
                $tb.Text = $line
                [void]$row.Children.Add($m); [void]$row.Children.Add($tb)
                [void]$hostPanel.Children.Add($row); continue
            }
            $tb.Text = $line; $tb.Margin = '0,0,0,6'
            [void]$hostPanel.Children.Add($tb)
        }
        $st.Scroll.ScrollToTop()
    }
    foreach ($p in $pages.Keys) {
        $b = New-Object Windows.Controls.Button
        $b.Content = $p; $b.Margin = '0,0,8,8'; $b.MinWidth = 90; $b.Tag = @{ St = $state; Page = $p }
        $b.Add_Click({ & $this.Tag.St.Show $this.Tag.St $this.Tag.Page })
        $state.Buttons[$p] = $b
        [void]$state.Tabs.Children.Add($b)
    }
    if (-not $pages.Contains($Topic)) { $Topic = @($pages.Keys)[0] }
    & $state.Show $state $Topic
    $w.FindName('HelpClose').Add_Click({ [Windows.Window]::GetWindow($this).Close() })
    [void]$w.ShowDialog()
}

#region DATA
# ---------------------------------------------------------------------------
#  The library (what was found), the online results and the "Not a match" lists
# ---------------------------------------------------------------------------
$script:Library = New-Object ExtMix.Library
$script:Online  = @{}   # song key -> @{ Checked; Artist; Song; Results = @(recordings) }

function Get-Folders { return @($script:Settings.Folders | Where-Object { $_ }) }
function Get-IgnoredSongKeys { return , [string[]]@($script:Settings.IgnoredSongs | ForEach-Object { $_.Key }) }

function Import-OnlineResult {
    $script:Online = @{}
    if (-not (Test-Path -LiteralPath $script:OnlinePath)) { return }
    try {
        $j = Get-Content -LiteralPath $script:OnlinePath -Raw -Encoding UTF8 | ConvertFrom-Json
        foreach ($p in $j.PSObject.Properties) {
            $v = $p.Value
            $script:Online[$p.Name] = @{ Checked = [string]$v.Checked; Artist = [string]$v.Artist; Song = [string]$v.Song; Results = @($v.Results | Where-Object { $_ }) }
        }
    } catch { Write-AppLog "online.json couldn't be read: $($_.Exception.Message)" }
}

function Save-OnlineResult {
    try {
        $o = [ordered]@{}
        foreach ($k in ($script:Online.Keys | Sort-Object)) { $o[$k] = [pscustomobject]$script:Online[$k] }
        ConvertTo-Json -InputObject ([pscustomobject]$o) -Depth 5 | Set-Content -LiteralPath $script:OnlinePath -Encoding UTF8
    } catch { Write-AppLog "online.json couldn't be saved: $($_.Exception.Message)" }
}

function ConvertTo-Recording($Saved) {
    <# A saved online result as an ExtMix.Recording (for the details list). #>
    $r = New-Object ExtMix.Recording
    $r.Id = [string]$Saved.Id; $r.Title = [string]$Saved.Title; $r.Disambiguation = [string]$Saved.Disambiguation
    $r.Seconds = [double]$Saved.Seconds; $r.Release = [string]$Saved.Release; $r.YearNum = [int]$Saved.YearNum; $r.Kind = [string]$Saved.Kind
    if (-not $r.Kind) { $r.Kind = 'standard' }
    return $r
}

function Get-OnlineMark([string]$Key) {
    if (-not $script:Online.ContainsKey($Key)) { return '' }
    $n = @($script:Online[$Key].Results).Count
    if ($n -eq 0) { return 'none found' }
    return "$n longer"
}

function Update-OnlineMark([string]$Key) {
    <# The Online column: on every file of one song, or of all songs. #>
    if ($Key) {
        $m = Get-OnlineMark $Key
        foreach ($t in $script:Library.Versions($Key)) { $t.Online = $m }
        return
    }
    $marks = @{}
    foreach ($k in $script:Online.Keys) { $marks[$k] = Get-OnlineMark $k }
    $script:Library.SetOnline($marks)
}

function Update-Library {
    <# Works out each file's kind again (after a scan, or a Not a match change) and redraws. #>
    $script:Library.Analyse([string[]]@($script:Settings.IgnoredFiles))
    Update-OnlineMark
    Update-View
}
#endregion DATA

#region FORMS
# ---------------------------------------------------------------------------
#  Music folders and Settings
# ---------------------------------------------------------------------------
function Show-FoldersForm {
    <# The music folders: Add folder (Windows' own folder picker), Remove folder. Returns $true when they changed. #>
    $x = @'
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        Width="720" Height="520" MinWidth="560" MinHeight="380" ShowInTaskbar="False" WindowStartupLocation="CenterOwner"
        FontFamily="Segoe UI" FontSize="14" Background="{Card}" Foreground="{Ink}">
  <Window.Resources>
STYLES
  </Window.Resources>
  <DockPanel Margin="22,18,22,16">
    <TextBlock DockPanel.Dock="Top" Text="Music folders" FontSize="18" FontWeight="SemiBold"/>
    <TextBlock DockPanel.Dock="Top" TextWrapping="Wrap" Foreground="{Soft}" Margin="0,4,0,12"
               Text="The folders your music is in. Scan my music reads these and every folder inside them. Removing one here takes it off the list only: nothing on your PC is touched."/>
    <DockPanel DockPanel.Dock="Bottom" Margin="0,14,0,0">
      <Button x:Name="BtnDone" DockPanel.Dock="Right" Content="Close" Margin="0" MinWidth="84" IsCancel="True"/>
      <StackPanel Orientation="Horizontal">
        <Button x:Name="BtnAdd" Style="{StaticResource Accent}">
          <StackPanel Orientation="Horizontal"><TextBlock Text="&#xE710;" Style="{StaticResource IconText}"/><TextBlock Text="Add folder..."/></StackPanel>
        </Button>
        <Button x:Name="BtnRemove" IsEnabled="False">
          <StackPanel Orientation="Horizontal"><TextBlock Text="&#xE738;" Style="{StaticResource IconText}"/><TextBlock Text="Remove folder"/></StackPanel>
        </Button>
        <Button x:Name="BtnOpen" Content="Open" IsEnabled="False" ToolTip="Open the folder in File Explorer"/>
      </StackPanel>
    </DockPanel>
    <Border Style="{StaticResource Card}" Background="{Field}" Padding="6">
      <Grid>
        <ListBox x:Name="LstFolders" Background="Transparent" BorderThickness="0" ScrollViewer.HorizontalScrollBarVisibility="Disabled"/>
        <TextBlock x:Name="TxtNone" Text="No music folders yet. Click Add folder... to pick one." Foreground="{Soft}" HorizontalAlignment="Center" VerticalAlignment="Center"/>
      </Grid>
    </Border>
  </DockPanel>
</Window>
'@
    $w = New-XamlWindow $x $script:Window
    $w.Title = "Music folders - $script:AppName"
    $lst = $w.FindName('LstFolders'); $none = $w.FindName('TxtNone')
    $btnRemove = $w.FindName('BtnRemove'); $btnOpen = $w.FindName('BtnOpen')
    $script:FoldersChanged = $false
    $fill = {
        $lst.Items.Clear()
        foreach ($f in Get-Folders) {
            $tb = New-Object Windows.Controls.TextBlock
            $tb.Text = $f; $tb.TextTrimming = 'CharacterEllipsis'; $tb.ToolTip = $f; $tb.Tag = $f
            if (-not (Test-Path -LiteralPath $f)) { $tb.Text = "$f   (not found: is the drive connected?)"; $tb.Foreground = Get-Brush 'Warn' }
            [void]$lst.Items.Add($tb)
        }
        $none.Visibility = $(if ($lst.Items.Count) { 'Collapsed' } else { 'Visible' })
        $btnRemove.IsEnabled = $false; $btnOpen.IsEnabled = $false
    }
    & $fill
    $lst.Add_SelectionChanged({ $on = $null -ne $lst.SelectedItem; $btnRemove.IsEnabled = $on; $btnOpen.IsEnabled = $on })
    $w.FindName('BtnAdd').Add_Click({
            $dlg = New-Object HomeTools.FolderDialog
            $dlg.Description = 'Pick a folder your music is in'
            $first = @(Get-Folders)[0]
            if ($first) { $dlg.SelectedPath = $first }
            if ($dlg.ShowDialog($w) -ne 'OK') { return }
            $p = $dlg.SelectedPath.TrimEnd('\')
            if ($p.Length -eq 2) { $p += '\' }   # a whole drive, such as M:\
            $have = Get-Folders
            if ($have | Where-Object { $_ -ieq $p }) { return }
            # A folder inside one already on the list (or holding one) would be read twice.
            $inside = $have | Where-Object { $p.StartsWith($_.TrimEnd('\') + '\', [StringComparison]::OrdinalIgnoreCase) } | Select-Object -First 1
            if ($inside) { [void](Show-AppMessage "$p is inside $inside, which is already on the list, so it's read already." -Owner $w); return }
            $holds = @($have | Where-Object { $_.StartsWith($p.TrimEnd('\') + '\', [StringComparison]::OrdinalIgnoreCase) })
            if ($holds.Count) {
                if (-not (Show-AppMessage "$p holds $($holds -join ', '), already on the list. Put $p on the list in its place?" -YesText 'Yes, use it' -NoText 'Cancel' -Owner $w)) { return }
                $have = @($have | Where-Object { $holds -notcontains $_ })
            }
            $script:Settings.Folders = @($have) + $p
            Save-AppSetting
            $script:FoldersChanged = $true
            & $fill
        })
    $btnRemove.Add_Click({
            $f = [string]$lst.SelectedItem.Tag
            if (-not $f) { return }
            $script:Settings.Folders = @(Get-Folders | Where-Object { $_ -ne $f })
            Save-AppSetting
            $script:FoldersChanged = $true
            & $fill
        })
    $btnOpen.Add_Click({ $f = [string]$lst.SelectedItem.Tag; if ($f -and (Test-Path -LiteralPath $f)) { Start-Process explorer.exe -ArgumentList "`"$f`"" } })
    $w.FindName('BtnDone').Add_Click({ $w.Close() })
    [void]$w.ShowDialog()
    return $script:FoldersChanged
}

function Show-Settings {
    $x = @'
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        Width="840" Height="880" MinWidth="640" MinHeight="600" ShowInTaskbar="False" WindowStartupLocation="CenterOwner"
        FontFamily="Segoe UI" FontSize="14" Background="{Card}" Foreground="{Ink}">
  <Window.Resources>
STYLES
  </Window.Resources>
  <DockPanel Margin="22,14,22,16">
    <DockPanel DockPanel.Dock="Bottom" Margin="0,14,0,0">
      <StackPanel DockPanel.Dock="Right" Orientation="Horizontal">
        <Button x:Name="BtnSave" Content="Save" Style="{StaticResource Accent}" MinWidth="84" IsDefault="True"/>
        <Button x:Name="BtnClose" Content="Close" MinWidth="84" Margin="0" IsCancel="True"/>
      </StackPanel>
      <TextBlock x:Name="TxtSaved" Foreground="{Good}" VerticalAlignment="Center"/>
    </DockPanel>
    <ScrollViewer VerticalScrollBarVisibility="Auto">
      <StackPanel Margin="0,0,8,0">
        <TextBlock Text="Look" Style="{StaticResource Section}" Margin="0,4,0,2"/>
        <StackPanel Orientation="Horizontal">
          <RadioButton x:Name="RbSystem" Content="Same as Windows" GroupName="Look" Margin="0,8,24,0"/>
          <RadioButton x:Name="RbLight" Content="Light" GroupName="Look" Margin="0,8,24,0"/>
          <RadioButton x:Name="RbDark" Content="Dark" GroupName="Look"/>
        </StackPanel>
        <TextBlock Text="Used from the next start." Foreground="{Soft}" FontSize="12.5" Margin="0,6,0,0"/>

        <TextBlock Text="Files marked Not a match" Style="{StaticResource Section}"/>
        <TextBlock TextWrapping="Wrap" Foreground="{Soft}" FontSize="12.5" Margin="0,0,0,6" Text="These count as ordinary versions. Put back lets the version words count again."/>
        <Border Style="{StaticResource Card}" Background="{Field}" Padding="4" Height="150">
          <Grid>
            <ListBox x:Name="LstFiles" Background="Transparent" BorderThickness="0" ScrollViewer.HorizontalScrollBarVisibility="Disabled"/>
            <TextBlock x:Name="TxtNoFiles" Text="None" Foreground="{Soft}" HorizontalAlignment="Center" VerticalAlignment="Center"/>
          </Grid>
        </Border>
        <StackPanel Orientation="Horizontal" Margin="0,8,0,0">
          <Button x:Name="BtnFileBack" Content="Put back" Style="{StaticResource Small}" IsEnabled="False"/>
          <Button x:Name="BtnFilesAll" Content="Put all back" Style="{StaticResource Small}"/>
        </StackPanel>

        <TextBlock Text="Songs hidden from Radio edit only" Style="{StaticResource Section}"/>
        <Border Style="{StaticResource Card}" Background="{Field}" Padding="4" Height="150">
          <Grid>
            <ListBox x:Name="LstSongs" Background="Transparent" BorderThickness="0" ScrollViewer.HorizontalScrollBarVisibility="Disabled"/>
            <TextBlock x:Name="TxtNoSongs" Text="None" Foreground="{Soft}" HorizontalAlignment="Center" VerticalAlignment="Center"/>
          </Grid>
        </Border>
        <StackPanel Orientation="Horizontal" Margin="0,8,0,0">
          <Button x:Name="BtnSongBack" Content="Put back" Style="{StaticResource Small}" IsEnabled="False"/>
          <Button x:Name="BtnSongsAll" Content="Put all back" Style="{StaticResource Small}"/>
        </StackPanel>

        <TextBlock Text="Kept on this PC" Style="{StaticResource Section}"/>
        <DockPanel Margin="0,2,0,0">
          <Button x:Name="BtnForgetOnline" DockPanel.Dock="Right" Content="Forget the online results" Style="{StaticResource Small}" Margin="0"/>
          <TextBlock x:Name="TxtOnlineInfo" TextWrapping="Wrap" VerticalAlignment="Center" Margin="0,0,12,0"/>
        </DockPanel>
        <DockPanel Margin="0,10,0,0">
          <Button x:Name="BtnForgetCache" DockPanel.Dock="Right" Content="Forget what was read" Style="{StaticResource Small}" Margin="0"/>
          <TextBlock x:Name="TxtCacheInfo" TextWrapping="Wrap" VerticalAlignment="Center" Margin="0,0,12,0"/>
        </DockPanel>
      </StackPanel>
    </ScrollViewer>
  </DockPanel>
</Window>
'@
    $w = New-XamlWindow $x $script:Window
    $w.Title = "Settings - $script:AppName"
    $f = @{}
    foreach ($n in 'RbSystem', 'RbLight', 'RbDark', 'LstFiles', 'TxtNoFiles', 'BtnFileBack', 'BtnFilesAll', 'LstSongs', 'TxtNoSongs', 'BtnSongBack', 'BtnSongsAll',
                   'BtnForgetOnline', 'TxtOnlineInfo', 'BtnForgetCache', 'TxtCacheInfo', 'BtnSave', 'BtnClose', 'TxtSaved') { $f[$n] = $w.FindName($n) }
    switch ($script:Settings.Look) { 'Light' { $f.RbLight.IsChecked = $true } 'Dark' { $f.RbDark.IsChecked = $true } default { $f.RbSystem.IsChecked = $true } }
    $script:SettingsChanged = $false
    $fill = {
        $f.LstFiles.Items.Clear(); $f.LstSongs.Items.Clear()
        foreach ($p in @($script:Settings.IgnoredFiles)) {
            $tb = New-Object Windows.Controls.TextBlock; $tb.Text = [IO.Path]::GetFileName($p); $tb.ToolTip = $p; $tb.Tag = $p; $tb.TextTrimming = 'CharacterEllipsis'
            [void]$f.LstFiles.Items.Add($tb)
        }
        foreach ($s in @($script:Settings.IgnoredSongs)) {
            $tb = New-Object Windows.Controls.TextBlock; $tb.Text = $s.Name; $tb.Tag = $s.Key; $tb.TextTrimming = 'CharacterEllipsis'
            [void]$f.LstSongs.Items.Add($tb)
        }
        $f.TxtNoFiles.Visibility = $(if ($f.LstFiles.Items.Count) { 'Collapsed' } else { 'Visible' })
        $f.TxtNoSongs.Visibility = $(if ($f.LstSongs.Items.Count) { 'Collapsed' } else { 'Visible' })
        $f.BtnFilesAll.IsEnabled = $f.LstFiles.Items.Count -gt 0; $f.BtnSongsAll.IsEnabled = $f.LstSongs.Items.Count -gt 0
        $f.BtnFileBack.IsEnabled = $false; $f.BtnSongBack.IsEnabled = $false
        $f.TxtOnlineInfo.Text = 'Online results: ' + (Get-Plural $script:Online.Count 'song checked' 'songs checked') + '. Forgetting them means checking again.'
        $cacheSize = if (Test-Path -LiteralPath $script:CachePath) { $len = (Get-Item -LiteralPath $script:CachePath).Length; if ($len -ge 1MB) { '{0:N1} MB' -f ($len / 1MB) } else { '{0:N0} KB' -f [Math]::Ceiling($len / 1KB) } } else { 'nothing yet' }
        $f.TxtCacheInfo.Text = "What was read from your music ($cacheSize). Forgetting it makes the next scan read every file again."
    }
    & $fill
    $f.LstFiles.Add_SelectionChanged({ $f.BtnFileBack.IsEnabled = $null -ne $f.LstFiles.SelectedItem })
    $f.LstSongs.Add_SelectionChanged({ $f.BtnSongBack.IsEnabled = $null -ne $f.LstSongs.SelectedItem })
    $f.BtnFileBack.Add_Click({
            $p = [string]$f.LstFiles.SelectedItem.Tag
            $script:Settings.IgnoredFiles = @($script:Settings.IgnoredFiles | Where-Object { $_ -ne $p })
            Save-AppSetting; $script:SettingsChanged = $true; & $fill
        })
    $f.BtnFilesAll.Add_Click({ $script:Settings.IgnoredFiles = @(); Save-AppSetting; $script:SettingsChanged = $true; & $fill })
    $f.BtnSongBack.Add_Click({
            $k = [string]$f.LstSongs.SelectedItem.Tag
            $script:Settings.IgnoredSongs = @($script:Settings.IgnoredSongs | Where-Object { $_.Key -ne $k })
            Save-AppSetting; $script:SettingsChanged = $true; & $fill
        })
    $f.BtnSongsAll.Add_Click({ $script:Settings.IgnoredSongs = @(); Save-AppSetting; $script:SettingsChanged = $true; & $fill })
    $f.BtnForgetOnline.Add_Click({
            if (-not $script:Online.Count) { return }
            if (-not (Show-AppMessage 'Forget every online result? Songs will need checking again.' -YesText 'Forget them' -NoText 'Cancel' -Owner $w)) { return }
            $script:Online = @{}; Save-OnlineResult; $script:SettingsChanged = $true; & $fill
        })
    $f.BtnForgetCache.Add_Click({
            if ($script:ScanJob -and -not $script:ScanJob.Finished) { [void](Show-AppMessage 'A scan is running. Wait for it to finish (or Cancel it) first.' -Owner $w); return }
            if (-not (Show-AppMessage 'Forget what was read from your music? The songs shown now stay until the next scan, which reads every file again.' -YesText 'Forget it' -NoText 'Cancel' -Owner $w)) { return }
            Remove-Item -LiteralPath $script:CachePath -Force -ErrorAction SilentlyContinue
            & $fill
        })
    $f.BtnSave.Add_Click({
            $script:Settings.Look = if ($f.RbLight.IsChecked) { 'Light' } elseif ($f.RbDark.IsChecked) { 'Dark' } else { 'System' }
            Save-AppSetting
            $f.TxtSaved.Text = 'Saved. The look changes from the next start.'
        })
    $f.BtnClose.Add_Click({ $w.Close() })
    [void]$w.ShowDialog()
    if ($script:SettingsChanged) { Update-Library }
}
#endregion FORMS

#region SCREEN
# ---------------------------------------------------------------------------
#  Main window: tabs and search on top, the songs in a table on the left,
#  every version of the chosen song (and what's out there) on the right.
# ---------------------------------------------------------------------------
$mainXaml = @'
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        Width="1560" Height="960" MinWidth="1180" MinHeight="720" WindowStartupLocation="CenterScreen"
        FontFamily="Segoe UI" FontSize="14" Background="{Page}" Foreground="{Ink}">
  <Window.Resources>
STYLES
    <Style x:Key="GripThumb" TargetType="Thumb">
      <Setter Property="Width" Value="8"/><Setter Property="Cursor" Value="SizeWE"/>
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="Thumb"><Border Background="Transparent"/></ControlTemplate></Setter.Value></Setter>
    </Style>
    <Style TargetType="DataGridColumnHeader">
      <Setter Property="Foreground" Value="{Soft}"/><Setter Property="FontWeight" Value="SemiBold"/><Setter Property="FontSize" Value="13"/><Setter Property="Cursor" Value="Hand"/>
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="DataGridColumnHeader">
        <Grid>
          <Border x:Name="B" Background="{Card}" BorderBrush="{Line}" BorderThickness="0,0,0,1" Padding="10,9,10,9">
            <StackPanel Orientation="Horizontal">
              <ContentPresenter VerticalAlignment="Center"/>
              <TextBlock x:Name="Arrow" FontFamily="Segoe MDL2 Assets" FontSize="9" Margin="7,1,0,0" Foreground="{Accent}" VerticalAlignment="Center"/>
            </StackPanel>
          </Border>
          <Thumb x:Name="PART_LeftHeaderGripper" HorizontalAlignment="Left" Style="{StaticResource GripThumb}"/>
          <Thumb x:Name="PART_RightHeaderGripper" HorizontalAlignment="Right" Style="{StaticResource GripThumb}"/>
        </Grid>
        <ControlTemplate.Triggers>
          <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="B" Property="Background" Value="{Hover}"/></Trigger>
          <Trigger Property="SortDirection" Value="Ascending"><Setter TargetName="Arrow" Property="Text" Value="&#xE70E;"/></Trigger>
          <Trigger Property="SortDirection" Value="Descending"><Setter TargetName="Arrow" Property="Text" Value="&#xE70D;"/></Trigger>
        </ControlTemplate.Triggers>
      </ControlTemplate></Setter.Value></Setter>
    </Style>
    <Style TargetType="DataGridRow">
      <Setter Property="Foreground" Value="{Ink}"/><Setter Property="Background" Value="Transparent"/>
      <Style.Triggers>
        <Trigger Property="ItemsControl.AlternationIndex" Value="1"><Setter Property="Background" Value="{Band}"/></Trigger>
        <Trigger Property="IsMouseOver" Value="True"><Setter Property="Background" Value="{Hover}"/></Trigger>
        <Trigger Property="IsSelected" Value="True"><Setter Property="Background" Value="{Select}"/></Trigger>
      </Style.Triggers>
    </Style>
    <Style TargetType="DataGridCell">
      <Setter Property="Foreground" Value="{Ink}"/>
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="DataGridCell">
        <Border Background="Transparent" Padding="10,0"><ContentPresenter VerticalAlignment="Center"/></Border>
      </ControlTemplate></Setter.Value></Setter>
    </Style>
    <Style x:Key="VersionRow" TargetType="ListBoxItem" BasedOn="{StaticResource {x:Type ListBoxItem}}">
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="ListBoxItem">
        <Border x:Name="B" Background="Transparent" BorderBrush="{Line}" BorderThickness="0,0,0,1" Padding="8,8"><ContentPresenter/></Border>
        <ControlTemplate.Triggers>
          <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="B" Property="Background" Value="{Hover}"/></Trigger>
          <Trigger Property="IsSelected" Value="True"><Setter TargetName="B" Property="Background" Value="{Select}"/></Trigger>
        </ControlTemplate.Triggers></ControlTemplate></Setter.Value></Setter>
    </Style>
  </Window.Resources>
  <DockPanel>
    <!-- Top: name, Music folders and Scan my music -->
    <Border DockPanel.Dock="Top" Background="{Card}" BorderBrush="{Line}" BorderThickness="0,0,0,1" Padding="18,12">
      <DockPanel>
        <StackPanel DockPanel.Dock="Right" Orientation="Horizontal" VerticalAlignment="Center">
          <Button x:Name="BtnFolders" ToolTip="Add or remove the folders your music is in">
            <StackPanel Orientation="Horizontal"><TextBlock Text="&#xE8B7;" Style="{StaticResource IconText}"/><TextBlock x:Name="TxtFoldersButton" Text="Music folders..."/></StackPanel>
          </Button>
          <Button x:Name="BtnScan" Style="{StaticResource Accent}" Margin="0" ToolTip="Read your music folders (only new and changed files after the first time)">
            <StackPanel Orientation="Horizontal"><TextBlock Text="&#xE72C;" Style="{StaticResource IconText}"/><TextBlock Text="Scan my music"/></StackPanel>
          </Button>
        </StackPanel>
        <StackPanel Orientation="Horizontal">
          <Image x:Name="ImgLogo" Width="38" Height="38" Margin="0,0,12,0" RenderOptions.BitmapScalingMode="HighQuality"/>
          <StackPanel VerticalAlignment="Center">
            <TextBlock Text="Extended &amp; 12-inch Mix Finder" FontSize="20" FontWeight="SemiBold"/>
            <TextBlock Text="The long versions in your music, and the songs you only have short" Foreground="{Soft}" FontSize="12"/>
          </StackPanel>
        </StackPanel>
      </DockPanel>
    </Border>

    <!-- Bottom: counts, progress, messages and buttons -->
    <Border DockPanel.Dock="Bottom" Background="{Card}" BorderBrush="{Line}" BorderThickness="0,1,0,0" Padding="18,8">
      <DockPanel VerticalAlignment="Center">
        <StackPanel DockPanel.Dock="Right" Orientation="Horizontal" VerticalAlignment="Center">
          <Button x:Name="BtnSettings" Content="Settings" Style="{StaticResource Small}"/>
          <Button x:Name="BtnHelp" Content="Help" Style="{StaticResource Small}" ToolTip="F1"/>
          <Button x:Name="BtnAbout" Content="About" Style="{StaticResource Small}" Margin="0"/>
        </StackPanel>
        <TextBlock x:Name="TxtCounts" DockPanel.Dock="Left" VerticalAlignment="Center" Margin="0,0,18,0"/>
        <StackPanel x:Name="PanelBusy" DockPanel.Dock="Left" Orientation="Horizontal" VerticalAlignment="Center" Visibility="Collapsed" Margin="0,0,14,0">
          <ProgressBar x:Name="BarBusy" Width="180" VerticalAlignment="Center" Margin="0,0,10,0"/>
          <Button x:Name="BtnCancel" Content="Cancel" Style="{StaticResource Small}" Margin="0"/>
        </StackPanel>
        <TextBlock x:Name="TxtStatus" VerticalAlignment="Center" TextTrimming="CharacterEllipsis" Foreground="{Soft}" Margin="0,0,16,0"/>
      </DockPanel>
    </Border>

    <Grid Margin="16,12,16,14">
      <Grid.RowDefinitions><RowDefinition Height="Auto"/><RowDefinition Height="*"/></Grid.RowDefinitions>
      <!-- Tabs and search -->
      <DockPanel Margin="0,0,0,12">
        <DockPanel DockPanel.Dock="Right" Width="380" VerticalAlignment="Center">
          <Button x:Name="BtnClearSearch" DockPanel.Dock="Right" Content="Clear" Style="{StaticResource Small}" Margin="6,0,0,0" IsEnabled="False" ToolTip="Empty the search box (Esc)"/>
          <Grid>
            <TextBox x:Name="TxtSearch" Height="34"/>
            <TextBlock x:Name="TxtSearchHint" Text="Search songs, artists, albums or files" Foreground="{Soft}" Margin="11,0,0,0" VerticalAlignment="Center" IsHitTestVisible="False"/>
          </Grid>
        </DockPanel>
        <WrapPanel VerticalAlignment="Center">
          <RadioButton x:Name="TabAll" Style="{StaticResource TabPill}" Tag="all"/>
          <RadioButton x:Name="TabExtended" Style="{StaticResource TabPill}" Tag="extended"/>
          <RadioButton x:Name="Tab12" Style="{StaticResource TabPill}" Tag="12inch"/>
          <RadioButton x:Name="TabRemix" Style="{StaticResource TabPill}" Tag="remix"/>
          <RadioButton x:Name="TabDub" Style="{StaticResource TabPill}" Tag="dub"/>
          <RadioButton x:Name="TabRadio" Style="{StaticResource TabPill}" Tag="radio"/>
        </WrapPanel>
      </DockPanel>

      <Grid Grid.Row="1">
        <Grid.ColumnDefinitions><ColumnDefinition Width="*"/><ColumnDefinition Width="14"/><ColumnDefinition Width="440"/></Grid.ColumnDefinitions>
        <!-- The songs -->
        <Border Style="{StaticResource Card}" ClipToBounds="True">
          <DockPanel>
            <Border DockPanel.Dock="Bottom" BorderBrush="{Line}" BorderThickness="0,1,0,0" Padding="12,10">
              <DockPanel>
                <TextBlock x:Name="TxtShown" DockPanel.Dock="Right" Foreground="{Soft}" VerticalAlignment="Center" Margin="12,0,0,0"/>
                <StackPanel Orientation="Horizontal">
                  <Button x:Name="BtnPlay" Style="{StaticResource Accent}" IsEnabled="False" ToolTip="Play it in your usual music player (Enter)">
                    <StackPanel Orientation="Horizontal"><TextBlock Text="&#xE768;" Style="{StaticResource IconText}"/><TextBlock Text="Play"/></StackPanel>
                  </Button>
                  <Button x:Name="BtnOpenFolder" IsEnabled="False" ToolTip="Open its folder in File Explorer, with the file picked out">
                    <StackPanel Orientation="Horizontal"><TextBlock Text="&#xE838;" Style="{StaticResource IconText}"/><TextBlock Text="Open folder"/></StackPanel>
                  </Button>
                  <Button x:Name="BtnCheck" IsEnabled="False">
                    <StackPanel Orientation="Horizontal"><TextBlock Text="&#xE774;" Style="{StaticResource IconText}"/><TextBlock x:Name="TxtCheck" Text="Check online"/></StackPanel>
                  </Button>
                  <Button x:Name="BtnExport" IsEnabled="False" ToolTip="Save this tab or everything as a spreadsheet (.csv) or a web page (.html)">
                    <StackPanel Orientation="Horizontal"><TextBlock Text="&#xE74E;" Style="{StaticResource IconText}"/><TextBlock Text="Export..."/></StackPanel>
                    <Button.ContextMenu>
                      <ContextMenu x:Name="MnuExport">
                        <MenuItem x:Name="MnuExportTab" Header="This tab as a spreadsheet (CSV)"/>
                        <MenuItem x:Name="MnuExportAll" Header="Everything as a spreadsheet (CSV)"/>
                  <Separator/>
                  <MenuItem x:Name="MnuHtmlTab" Header="This tab as a web page (HTML)"/>
                  <MenuItem x:Name="MnuHtmlAll" Header="Everything as a web page (HTML)"/>
                      </ContextMenu>
                    </Button.ContextMenu>
                  </Button>
                  <CheckBox x:Name="ChkStrict" Content="Only songs with a radio edit, 7-inch or single version" VerticalAlignment="Center" Margin="8,0,0,0" Visibility="Collapsed"/>
                </StackPanel>
              </DockPanel>
            </Border>
            <Grid>
              <DataGrid x:Name="GridSongs" AutoGenerateColumns="False" IsReadOnly="True" HeadersVisibility="Column" GridLinesVisibility="None"
                        Background="Transparent" AlternationCount="2" BorderThickness="0" Foreground="{Ink}"
                        SelectionMode="Single" SelectionUnit="FullRow" CanUserResizeRows="False" CanUserAddRows="False" CanUserDeleteRows="False"
                        CanUserReorderColumns="True" RowHeight="36" EnableRowVirtualization="True" EnableColumnVirtualization="True"
                        VirtualizingPanel.IsVirtualizing="True" VirtualizingPanel.VirtualizationMode="Recycling" HorizontalScrollBarVisibility="Auto"
                        FocusVisualStyle="{x:Null}">
                <DataGrid.Resources>
                  <SolidColorBrush x:Key="{x:Static SystemColors.ControlBrushKey}" Color="Transparent"/>
                  <Style TargetType="TextBlock"><Setter Property="TextTrimming" Value="CharacterEllipsis"/></Style>
                </DataGrid.Resources>
                <DataGrid.ContextMenu>
                  <ContextMenu x:Name="MnuSong">
                    <MenuItem x:Name="MnuPlay" Header="Play"/>
                    <MenuItem x:Name="MnuFolder" Header="Open folder"/>
                    <MenuItem x:Name="MnuCopy" Header="Copy name"/>
                    <Separator/>
                    <MenuItem x:Name="MnuCheck" Header="Check online for longer versions"/>
                    <Separator/>
                    <MenuItem x:Name="MnuIgnore" Header="Not a match"/>
                  </ContextMenu>
                </DataGrid.ContextMenu>
                <DataGrid.Columns>
                  <DataGridTextColumn Header="Song" Binding="{Binding Display}" Width="2*" MinWidth="160" SortMemberPath="Display"/>
                  <DataGridTextColumn Header="Artist" Binding="{Binding Artist}" Width="1.3*" MinWidth="110"/>
                  <DataGridTextColumn Header="Year" Binding="{Binding Year}" Width="66" SortMemberPath="YearNum"/>
                  <DataGridTemplateColumn Header="Version" Width="128" SortMemberPath="VersionOrder">
                    <DataGridTemplateColumn.CellTemplate><DataTemplate>
                      <Border Style="{StaticResource Pill}" Background="{Binding PillColour}" ToolTip="{Binding VersionTip}"><TextBlock Style="{StaticResource PillText}" Text="{Binding Version}"/></Border>
                    </DataTemplate></DataGridTemplateColumn.CellTemplate>
                  </DataGridTemplateColumn>
                  <DataGridTextColumn Header="Length" Binding="{Binding Length}" Width="74" SortMemberPath="Seconds"/>
                  <DataGridTextColumn Header="Album" Binding="{Binding Album}" Width="1.3*" MinWidth="100"/>
                  <DataGridTextColumn Header="Online" Binding="{Binding Online}" Width="104"/>
                  <DataGridTextColumn Header="File" Binding="{Binding FileName}" Width="1.4*" MinWidth="120"/>
                </DataGrid.Columns>
              </DataGrid>
              <StackPanel x:Name="PanelWelcome" VerticalAlignment="Center" HorizontalAlignment="Center" MaxWidth="560" Visibility="Collapsed">
                <Image x:Name="ImgBig" Width="96" Height="96" Margin="0,0,0,16" RenderOptions.BitmapScalingMode="HighQuality"/>
                <TextBlock x:Name="TxtWelcome" TextWrapping="Wrap" TextAlignment="Center" FontSize="15" LineHeight="23"/>
                <Button x:Name="BtnWelcome" Style="{StaticResource Accent}" HorizontalAlignment="Center" Margin="0,18,0,0"/>
              </StackPanel>
              <TextBlock x:Name="TxtEmpty" VerticalAlignment="Center" HorizontalAlignment="Center" TextAlignment="Center" TextWrapping="Wrap" MaxWidth="520" Foreground="{Soft}" Visibility="Collapsed"/>
            </Grid>
          </DockPanel>
        </Border>

        <!-- Every version of the chosen song -->
        <Border Grid.Column="2" Style="{StaticResource Card}" Padding="16,14">
          <Grid>
            <TextBlock x:Name="TxtNoDetails" Text="Pick a song to see every version of it you have." TextWrapping="Wrap" Foreground="{Soft}" VerticalAlignment="Center" HorizontalAlignment="Center" TextAlignment="Center"/>
            <Grid x:Name="PanelDetails" Visibility="Collapsed">
              <Grid.RowDefinitions>
                <RowDefinition Height="Auto"/><RowDefinition Height="Auto"/><RowDefinition Height="*"/><RowDefinition Height="Auto"/><RowDefinition Height="Auto"/><RowDefinition Height="*"/><RowDefinition Height="Auto"/>
              </Grid.RowDefinitions>
              <StackPanel>
                <TextBlock x:Name="TxtDetSong" FontSize="19" FontWeight="SemiBold" TextWrapping="Wrap"/>
                <TextBlock x:Name="TxtDetArtist" Foreground="{Soft}" TextWrapping="Wrap" Margin="0,2,0,0"/>
              </StackPanel>
              <TextBlock Grid.Row="1" x:Name="TxtDetHave" Style="{StaticResource Section}" Margin="0,16,0,4"/>
              <ListBox Grid.Row="2" x:Name="LstVersions" Background="Transparent" BorderThickness="0" ItemContainerStyle="{StaticResource VersionRow}" ScrollViewer.HorizontalScrollBarVisibility="Disabled">
                <ListBox.ItemTemplate><DataTemplate>
                  <StackPanel>
                    <DockPanel>
                      <TextBlock DockPanel.Dock="Right" Text="{Binding Length}" Foreground="{Soft}" Margin="8,0,0,0" VerticalAlignment="Center"/>
                      <Border DockPanel.Dock="Left" Style="{StaticResource Pill}" Background="{Binding PillColour}" Margin="0,0,8,0" ToolTip="{Binding VersionTip}"><TextBlock Style="{StaticResource PillText}" Text="{Binding Version}"/></Border>
                      <TextBlock Text="{Binding Display}" TextTrimming="CharacterEllipsis" VerticalAlignment="Center" ToolTip="{Binding Display}"/>
                    </DockPanel>
                    <TextBlock Text="{Binding DetailLine}" Foreground="{Soft}" FontSize="12.5" TextTrimming="CharacterEllipsis" Margin="0,4,0,0" ToolTip="{Binding Path}"/>
                  </StackPanel>
                </DataTemplate></ListBox.ItemTemplate>
              </ListBox>
              <DockPanel Grid.Row="3" Margin="0,16,0,4">
                <Button x:Name="BtnCheckOne" DockPanel.Dock="Right" Content="Check online" Style="{StaticResource Small}" Margin="0" ToolTip="Ask MusicBrainz which longer versions of this song exist"/>
                <TextBlock Text="Longer versions out there" Style="{StaticResource Section}" Margin="0" VerticalAlignment="Center"/>
              </DockPanel>
              <TextBlock Grid.Row="4" x:Name="TxtOnline" TextWrapping="Wrap" Foreground="{Soft}" FontSize="12.5" Margin="0,2,0,6"/>
              <ListBox Grid.Row="5" x:Name="LstOnline" Background="Transparent" BorderThickness="0" ItemContainerStyle="{StaticResource VersionRow}" ScrollViewer.HorizontalScrollBarVisibility="Disabled">
                <ListBox.ItemTemplate><DataTemplate>
                  <StackPanel>
                    <DockPanel>
                      <TextBlock DockPanel.Dock="Right" Text="{Binding Length}" Foreground="{Soft}" Margin="8,0,0,0" VerticalAlignment="Center"/>
                      <Border DockPanel.Dock="Left" Style="{StaticResource Pill}" Background="{Binding PillColour}" Margin="0,0,8,0"><TextBlock Style="{StaticResource PillText}" Text="{Binding Version}"/></Border>
                      <TextBlock Text="{Binding FullTitle}" TextTrimming="CharacterEllipsis" VerticalAlignment="Center" ToolTip="{Binding FullTitle}"/>
                    </DockPanel>
                    <TextBlock Text="{Binding Where}" Foreground="{Soft}" FontSize="12.5" TextTrimming="CharacterEllipsis" Margin="0,4,0,0"/>
                  </StackPanel>
                </DataTemplate></ListBox.ItemTemplate>
              </ListBox>
              <TextBlock Grid.Row="6" Margin="0,8,0,0"><Hyperlink x:Name="LnkMusicBrainz" Foreground="{Accent}">Look on MusicBrainz</Hyperlink></TextBlock>
            </Grid>
          </Grid>
        </Border>
      </Grid>
    </Grid>
  </DockPanel>
</Window>
'@

function Set-Status([string]$Text, [string]$Tone = 'Soft') {
    $script:UI.TxtStatus.Text = $Text
    $script:UI.TxtStatus.Foreground = Get-Brush $Tone
    $script:UI.TxtStatus.ToolTip = $Text
}

function Invoke-Safely([scriptblock]$Action) {
    try { & $Action }
    catch {
        Write-AppLog "Error: $($_.Exception.Message) $($_.InvocationInfo.PositionMessage)"
        Set-Status "Something went wrong: $($_.Exception.Message)" 'Bad'
    }
}

$script:TabNames = [ordered]@{ all = 'All'; extended = 'Extended'; '12inch' = '12-inch'; remix = 'Remix'; dub = 'Dub & Instrumental'; radio = 'Radio edit only' }
$script:Tab = 'all'

function Get-Selected { return $script:UI.GridSongs.SelectedItem }

function Update-Tabs {
    $search = $script:UI.TxtSearch.Text
    $ig = Get-IgnoredSongKeys
    $strict = [bool]$script:Settings.StrictRadio
    foreach ($rb in $script:TabButtons) {
        $n = $script:Library.Count([string]$rb.Tag, $search, $ig, $strict)
        $rb.Content = '{0}  {1:N0}' -f $script:TabNames[[string]$rb.Tag], $n
    }
}

function Update-View {
    <# Fills the table for the tab and search, keeping the sort and the chosen song where it can. #>
    $ui = $script:UI
    $keep = Get-Selected
    $sorts = @($ui.GridSongs.Items.SortDescriptions)
    $sortCols = @($ui.GridSongs.Columns | Where-Object { $_.SortDirection } | ForEach-Object { @{ Col = $_; Dir = $_.SortDirection } })
    $rows = $script:Library.Filter($script:Tab, $ui.TxtSearch.Text, (Get-IgnoredSongKeys), [bool]$script:Settings.StrictRadio)
    $ui.GridSongs.ItemsSource = $rows
    foreach ($s in $sorts) { $ui.GridSongs.Items.SortDescriptions.Add($s) }
    foreach ($c in $sortCols) { $c.Col.SortDirection = $c.Dir }
    if ($keep -and $rows.Contains($keep)) { $ui.GridSongs.SelectedItem = $keep; $ui.GridSongs.ScrollIntoView($keep) }
    Update-Tabs

    $total = $script:Library.Tracks.Count
    $songs = @($rows | Select-Object -ExpandProperty SongKey -Unique).Count
    $ui.TxtShown.Text = if ($rows.Count) { '{0} {1} {2}' -f (Get-Plural $rows.Count 'file' 'files'), $script:Dot, (Get-Plural $songs 'song' 'songs') } else { '' }
    $ui.TxtCounts.Text = if ($total) { '{0} in {1}' -f (Get-Plural $total 'music file' 'music files'), (Get-Plural $script:Library.Groups.Count 'song' 'songs') } else { '' }
    $ui.BtnExport.IsEnabled = $total -gt 0
    $ui.ChkStrict.Visibility = $(if ($script:Tab -eq 'radio') { 'Visible' } else { 'Collapsed' })

    # Nothing to show: say why.
    $folders = Get-Folders
    $ui.PanelWelcome.Visibility = 'Collapsed'; $ui.TxtEmpty.Visibility = 'Collapsed'
    if (-not $folders.Count) {
        $ui.TxtWelcome.Text = "Pick the folders your music is in, then click Scan my music.`nYour music files are only read, never changed."
        $ui.BtnWelcome.Content = 'Add a music folder...'; $ui.BtnWelcome.Tag = 'folders'
        $ui.PanelWelcome.Visibility = 'Visible'
    } elseif (-not $total) {
        $ui.TxtWelcome.Text = "Ready to look through $(Get-Plural $folders.Count 'music folder' 'music folders').`nClick Scan my music to start."
        $ui.BtnWelcome.Content = 'Scan my music'; $ui.BtnWelcome.Tag = 'scan'
        $ui.PanelWelcome.Visibility = $(if ($script:ScanJob -and -not $script:ScanJob.Finished) { 'Collapsed' } else { 'Visible' })
    } elseif (-not $rows.Count) {
        $ui.TxtEmpty.Text = if ($ui.TxtSearch.Text.Trim()) { 'Nothing on this tab matches your search.' }
                            elseif ($script:Tab -eq 'radio') { 'Every song here has a long version in your music.' }
                            else { "None found in your music." }
        $ui.TxtEmpty.Visibility = 'Visible'
    }
    Update-Buttons
    Update-Details
}

function Update-Buttons {
    $ui = $script:UI
    $t = Get-Selected
    $ui.BtnPlay.IsEnabled = $null -ne $t
    $ui.BtnOpenFolder.IsEnabled = $null -ne $t
    $busy = $script:OnlineJob -and -not $script:OnlineJob.Finished
    if ($script:Tab -eq 'radio') {
        $ui.TxtCheck.Text = 'Check all online'
        $ui.BtnCheck.ToolTip = 'Ask MusicBrainz about every song on this tab (one a second); songs checked in the last 30 days are skipped'
        $ui.BtnCheck.IsEnabled = -not $busy -and $ui.GridSongs.Items.Count -gt 0
    } else {
        $ui.TxtCheck.Text = 'Check online'
        $ui.BtnCheck.ToolTip = 'Ask MusicBrainz which longer versions of the chosen song exist'
        $ui.BtnCheck.IsEnabled = -not $busy -and $null -ne $t
    }
    $ui.BtnCheckOne.IsEnabled = -not $busy
}

function Update-Details {
    <# The right-hand side: every version of the chosen song, and the online results. #>
    $ui = $script:UI
    $t = Get-Selected
    if (-not $t) { $ui.PanelDetails.Visibility = 'Collapsed'; $ui.TxtNoDetails.Visibility = 'Visible'; $script:DetailKey = $null; return }
    $ui.PanelDetails.Visibility = 'Visible'; $ui.TxtNoDetails.Visibility = 'Collapsed'
    $versions = $script:Library.Versions($t.SongKey)
    $script:DetailKey = $t.SongKey
    $ui.TxtDetSong.Text = $(if ($t.SongName) { $t.SongName } else { $t.Display })
    $ui.TxtDetArtist.Text = $(if ($t.Artist) { $t.Artist } else { '(no artist)' })
    $ui.TxtDetHave.Text = 'Versions you have ({0})' -f $versions.Count
    $ui.LstVersions.ItemsSource = $versions
    $ui.LstVersions.SelectedItem = $t
    $ui.LnkMusicBrainz.NavigateUri = [Uri][ExtMix.MusicBrainz]::WebSearchUrl($t.Artist, $t.SongName)
    $o = $script:Online[$t.SongKey]
    if (-not $o) {
        $ui.LstOnline.ItemsSource = $null
        $ui.TxtOnline.Text = if ($script:Library.HasLong($t.SongKey)) { 'Not checked yet. You already have a long version; Check online lists any even longer ones.' } else { 'Not checked yet. Check online asks MusicBrainz which longer versions were released.' }
    } else {
        $recs = @($o.Results | ForEach-Object { ConvertTo-Recording $_ })
        $ui.LstOnline.ItemsSource = $recs
        $when = $o.Checked
        $ui.TxtOnline.Text = if ($recs.Count) { 'Longer than your longest copy ({0}), found on MusicBrainz on {1}:' -f [ExtMix.Track]::Clock(($versions | Measure-Object Seconds -Maximum).Maximum), $when }
                             else { "MusicBrainz knows no version longer than yours (checked $when)." }
    }
}

function Select-Tab([string]$Tab) {
    $script:Tab = $Tab
    $script:Settings.LastTab = $Tab
    foreach ($rb in $script:TabButtons) { if ([string]$rb.Tag -eq $Tab -and -not $rb.IsChecked) { $rb.IsChecked = $true } }
    Update-View
}

# ---------------------------------------------------------------------------
#  Play, open folder, copy, Not a match
# ---------------------------------------------------------------------------
function Invoke-Play($Track = (Get-Selected)) {
    if (-not $Track) { return }
    if (-not (Test-Path -LiteralPath $Track.Path)) { Set-Status "Can't find $($Track.Path) (moved, renamed, or on a drive that isn't connected?). Scan my music again to update the list." 'Warn'; return }
    try { Start-Process -FilePath $Track.Path; Set-Status "Playing $($Track.Display) in your music player." }
    catch { Set-Status "Windows couldn't play it: $($_.Exception.Message). Is a music player set for $([IO.Path]::GetExtension($Track.Path)) files?" 'Bad' }
}

function Show-InFolder($Track = (Get-Selected)) {
    if (-not $Track) { return }
    if (Test-Path -LiteralPath $Track.Path) { Start-Process explorer.exe -ArgumentList "/select,`"$($Track.Path)`"" }
    elseif (Test-Path -LiteralPath $Track.Folder) { Start-Process explorer.exe -ArgumentList "`"$($Track.Folder)`"" }
    else { Set-Status "Can't find the folder $($Track.Folder)." 'Warn' }
}

function Copy-SongName($Track = (Get-Selected)) {
    if (-not $Track) { return }
    $name = if ($Track.Artist) { "$($Track.Artist) - $($Track.Display)" } else { $Track.Display }
    try { [Windows.Clipboard]::SetText($name); Set-Status "Copied: $name" } catch { Set-Status "Couldn't copy: $($_.Exception.Message)" 'Bad' }
}

function Set-NotAMatch($Track = (Get-Selected)) {
    if (-not $Track) { return }
    if ($script:Tab -eq 'radio') {
        $name = "$($Track.SongName) - $($Track.Artist)"
        $script:Settings.IgnoredSongs = @($script:Settings.IgnoredSongs) + [pscustomobject]@{ Key = $Track.SongKey; Name = $name }
        Save-AppSetting
        Update-View
        Set-Status "$name is hidden from Radio edit only. Settings can put it back." 'Good'
    } else {
        if (@($script:Settings.IgnoredFiles) -contains $Track.Path) { return }
        $script:Settings.IgnoredFiles = @($script:Settings.IgnoredFiles) + $Track.Path
        Save-AppSetting
        Update-Library
        Set-Status "$($Track.FileName) now counts as an ordinary version. Settings can put it back." 'Good'
    }
}

# ---------------------------------------------------------------------------
#  Scan my music
# ---------------------------------------------------------------------------
function Start-Scan {
    if ($script:ScanJob -and -not $script:ScanJob.Finished) { return }
    $folders = @(Get-Folders)
    if (-not $folders.Count) {
        if (-not (Show-FoldersForm)) { return }
        $folders = @(Get-Folders)
        if (-not $folders.Count) { return }
    }
    $here = @($folders | Where-Object { Test-Path -LiteralPath $_ })
    $gone = @($folders | Where-Object { $here -notcontains $_ })
    if (-not $here.Count) { Set-Status "None of your music folders can be found ($($gone -join ', ')). Is the drive connected?" 'Bad'; return }
    $job = New-Object ExtMix.ScanJob
    $job.Folders = [string[]]$here
    $job.CachePath = $script:CachePath
    $script:ScanJob = $job
    $script:ScanMissing = $gone
    $job.Start()
    $script:UI.BtnScan.IsEnabled = $false
    $script:UI.PanelBusy.Visibility = 'Visible'; $script:UI.BarBusy.IsIndeterminate = $true
    $script:UI.PanelWelcome.Visibility = 'Collapsed'
    Set-Status 'Looking for music files...'
    Write-AppLog "Scan started: $($here -join '; ')"
}

function Watch-Scan {
    $job = $script:ScanJob
    if (-not $job) { return }
    $ui = $script:UI
    if (-not $job.Finished) {
        if ($job.Listing) { Set-Status ('Looking for music files... {0:N0} found' -f $job.Total) }
        else {
            $ui.BarBusy.IsIndeterminate = $false
            $ui.BarBusy.Value = $(if ($job.Total) { 100.0 * $job.Done / $job.Total } else { 0 })
            Set-Status ('Reading your music: {0:N0} of {1:N0} ({2:N0} new or changed)' -f $job.Done, $job.Total, $job.Fresh)
        }
        return
    }
    $script:ScanJob = $null
    $ui.BtnScan.IsEnabled = $true; $ui.PanelBusy.Visibility = 'Collapsed'
    if ($job.Cancel) { Set-Status 'Scan stopped. Showing what was found before.' 'Warn'; Update-View; return }
    if (-not $job.Result) { Set-Status "The scan didn't finish: $($job.Error)" 'Bad'; Write-AppLog "Scan failed: $($job.Error)"; Update-View; return }
    $script:Library.SetTracks($job.Result)
    $script:Settings.LastScan = (Get-Date).ToString('yyyy-MM-dd HH:mm')
    Save-AppSetting
    Update-Library
    $secs = [int]((Get-Date) - $job.Started).TotalSeconds
    $long = @($script:Library.Tracks | Where-Object { [ExtMix.Kinds]::IsLong($_.Kind) }).Count
    $msg = 'Found {0}, {1} long versions (extended, 12-inch, maxi, club or longer). {2:N0} new or changed, read in {3}s.' -f (Get-Plural $job.Result.Count 'music file' 'music files'), ('{0:N0}' -f $long), $job.Fresh, $secs
    if ($script:ScanMissing.Count) { $msg += " Not found (left out): $($script:ScanMissing -join ', ')." }
    if ($job.Error) { $msg += " $($job.Error)" }
    Set-Status $msg $(if ($script:ScanMissing.Count -or $job.Error) { 'Warn' } else { 'Good' })
    Write-AppLog "Scan done: $($job.Result.Count) files, $($job.Fresh) read, $secs s. $($job.Error)"
}

# ---------------------------------------------------------------------------
#  Check online (MusicBrainz)
# ---------------------------------------------------------------------------
function New-OnlineItem([string]$Key) {
    $v = $script:Library.Versions($Key)
    if (-not $v.Count) { return $null }
    $first = $v | Where-Object { $_.Artist } | Select-Object -First 1
    if (-not $first) { $first = $v[0] }
    $it = New-Object ExtMix.OnlineItem
    $it.Key = $Key; $it.Artist = $first.Artist; $it.Song = $first.SongName
    $it.LongestOwned = ($v | Measure-Object Seconds -Maximum).Maximum
    return $it
}

function Start-OnlineCheck([string[]]$Keys, [switch]$All) {
    if ($script:OnlineJob -and -not $script:OnlineJob.Finished) { return }
    $items = New-Object System.Collections.Generic.List[ExtMix.OnlineItem]
    $skipped = 0
    foreach ($k in ($Keys | Select-Object -Unique)) {
        if ($All -and $script:Online.ContainsKey($k)) {
            $d = [datetime]::MinValue
            if ([datetime]::TryParse($script:Online[$k].Checked, [ref]$d) -and ((Get-Date) - $d).TotalDays -lt 30) { $skipped++; continue }
        }
        $it = New-OnlineItem $k
        if ($it -and $it.Song) { $items.Add($it) }
    }
    if (-not $items.Count) { Set-Status $(if ($skipped) { "All $skipped songs here were checked in the last 30 days." } else { 'Nothing to check.' }); return }
    if ($All -and $items.Count -gt 1) {
        $mins = [Math]::Ceiling($items.Count * 1.2 / 60)
        $q = "Check $(Get-Plural $items.Count 'song' 'songs') on MusicBrainz? It asks one a second, so this takes about $(Get-Plural $mins 'minute' 'minutes'). You can keep using the app, and Cancel stops it."
        if ($skipped) { $q += " ($skipped checked in the last 30 days are skipped.)" }
        if (-not (Show-AppMessage $q -YesText 'Check them' -NoText 'Not now')) { return }
    }
    $job = New-Object ExtMix.OnlineJob
    $job.Items = $items
    $job.UserAgent = $script:UserAgent
    $script:OnlineJob = $job
    $script:OnlineSaved = 0
    $job.Start()
    $ui = $script:UI
    $ui.PanelBusy.Visibility = 'Visible'; $ui.BarBusy.IsIndeterminate = $items.Count -eq 1; $ui.BarBusy.Value = 0
    Set-Status "Asking MusicBrainz about $(Get-Plural $items.Count 'song' 'songs')..."
    Update-Buttons
}

function Save-OnlineAnswer([ExtMix.OnlineItem]$It) {
    $recs = [ExtMix.MusicBrainz]::Parse($It.Json)
    $longer = [ExtMix.MusicBrainz]::Longer($recs, $It.Artist, $It.Song, $It.LongestOwned)
    $script:Online[$It.Key] = @{
        Checked = (Get-Date).ToString('yyyy-MM-dd'); Artist = $It.Artist; Song = $It.Song
        Results = @($longer | ForEach-Object { [pscustomobject]@{ Id = $_.Id; Title = $_.Title; Disambiguation = $_.Disambiguation; Seconds = [Math]::Round($_.Seconds, 1); Release = $_.Release; YearNum = $_.YearNum; Kind = $_.Kind } })
    }
    Update-OnlineMark $It.Key
    if ($script:DetailKey -eq $It.Key) { Update-Details }
    return $longer.Count
}

function Watch-Online {
    $job = $script:OnlineJob
    if (-not $job) { return }
    $it = $null
    while ($job.Answers.TryDequeue([ref]$it)) {
        if ($it.Error) {
            Write-AppLog "MusicBrainz: $($it.Artist) - $($it.Song): $($it.Error)"
            $script:OnlineErrors++
            $script:OnlineLastError = $it.Error
        } else {
            try { $n = Save-OnlineAnswer $it; $script:OnlineFound += [int]($n -gt 0) } catch { Write-AppLog "MusicBrainz answer for $($it.Song): $($_.Exception.Message)"; $script:OnlineErrors++ }
            $script:OnlineSaved++
            if ($script:OnlineSaved % 20 -eq 0) { Save-OnlineResult }
        }
    }
    $total = $job.Items.Count
    if (-not $job.Finished) {
        if ($total -gt 1) {
            $script:UI.BarBusy.Value = 100.0 * $job.Done / $total
            $left = [Math]::Ceiling(($total - $job.Done) * 1.2 / 60)
            Set-Status ('Checking online: {0:N0} of {1:N0} songs ({2} longer found so far, about {3} left)' -f $job.Done, $total, $script:OnlineFound, (Get-Plural $left 'minute' 'minutes'))
        }
        return
    }
    $script:OnlineJob = $null
    Save-OnlineResult
    $script:UI.PanelBusy.Visibility = 'Collapsed'
    Update-Buttons
    if ($script:OnlineErrors -and $script:OnlineSaved -eq 0) {
        if ($script:OnlineLastError -match '^(503|429)') { Set-Status "MusicBrainz is busy right now ($script:OnlineLastError). Try again in a few minutes." 'Warn' }
        else { Set-Status "MusicBrainz couldn't be reached: $script:OnlineLastError. Is the PC online? Try again in a minute." 'Bad' }
    } elseif ($total -eq 1) {
        $o = $script:Online[$job.Items[0].Key]
        $n = if ($o) { @($o.Results).Count } else { 0 }
        Set-Status $(if ($n) { "MusicBrainz lists $(Get-Plural $n 'longer version' 'longer versions') of $($job.Items[0].Song)." } else { "MusicBrainz knows no version of $($job.Items[0].Song) longer than yours." }) $(if ($n) { 'Good' } else { 'Soft' })
    } else {
        $msg = "Checked $(Get-Plural $script:OnlineSaved 'song' 'songs'): $(Get-Plural $script:OnlineFound 'has' 'have') longer versions out there (see the Online column)."
        if ($job.Cancel) { $msg = "Stopped. $msg" }
        if ($script:OnlineErrors) { $msg += " $(Get-Plural $script:OnlineErrors "couldn't be checked" "couldn't be checked") ($script:OnlineLastError)." }
        Set-Status $msg 'Good'
    }
    $script:OnlineErrors = 0; $script:OnlineFound = 0
}

# ---------------------------------------------------------------------------
#  Export (CSV spreadsheet or web page)
# ---------------------------------------------------------------------------
function Export-SongList {
    <# Saves this tab (or everything) as a .csv spreadsheet or, with -Html, a self-contained .html page. -Path skips the Save box (tests). #>
    param([switch]$All, [switch]$Html, [string]$Path)
    $rows = if ($All) { $script:Library.Filter('all', '', [string[]]@(), $false) } else { @($script:UI.GridSongs.Items) }
    if (-not @($rows).Count) { Set-Status 'Nothing to export.' 'Warn'; return }
    $what = if ($All) { 'Everything' } else { $script:TabNames[$script:Tab] }
    if (-not $Path) {
        $dlg = New-Object Microsoft.Win32.SaveFileDialog
        $dlg.Title = if ($Html) { 'Export a web page' } else { 'Export a spreadsheet' }
        $dlg.Filter = if ($Html) { 'Web page (*.html)|*.html' } else { 'CSV spreadsheet (*.csv)|*.csv' }
        $dlg.FileName = "Mix Finder - $($what -replace '&', 'and') - $((Get-Date).ToString('yyyy-MM-dd')).$(if ($Html) { 'html' } else { 'csv' })"
        $dlg.InitialDirectory = [Environment]::GetFolderPath('MyDocuments')
        if (-not $dlg.ShowDialog($script:Window)) { return }
        $Path = $dlg.FileName
    }
    if ($Html) {
        $shows = if ($All) { 'Everything found' } else { $what }
        if (-not $All -and $script:UI.TxtSearch.Text.Trim()) { $shows += " (search: $($script:UI.TxtSearch.Text.Trim()))" }
        $page = [ExtMix.HtmlReport]::Build([ExtMix.Track[]]@($rows), $script:AppName, $shows, (Get-Date).ToString('d MMMM yyyy, HH:mm'),
            @(Get-Folders).Count, "Made with $script:AppName v$script:AppVersion  $script:Dot  $script:RepoUrl")
        [IO.File]::WriteAllText($Path, $page, (New-Object Text.UTF8Encoding $false))
    } else {
        $out = foreach ($t in $rows) {
            [pscustomobject][ordered]@{ Song = $t.Display; Artist = $t.Artist; Year = $t.Year; Version = $t.Version; Length = $t.Length; Album = $t.Album; File = $t.FileName; Folder = $t.Folder; Online = $t.Online }
        }
        $out | Export-Csv -LiteralPath $Path -NoTypeInformation -Encoding UTF8
    }
    Set-Status "Saved $(Get-Plural @($rows).Count 'row' 'rows') to $Path" 'Good'
    if ($Html -and -not $PSBoundParameters.ContainsKey('Path') -and
        (Show-AppMessage "Saved the web page:`n$Path`n`nOpen it now?" -YesText 'Open it' -NoText 'Not now')) {
        Start-Process -FilePath $Path
    }
}
#endregion SCREEN

# ---------------------------------------------------------------------------
#  Start
# ---------------------------------------------------------------------------
try {
    $window = New-XamlWindow $mainXaml
    $script:Window = $window
    $window.Title = "$script:AppName v$script:AppVersion"   # name and version, so the title bar always shows which build is running
    $ui = @{}
    foreach ($n in 'BtnFolders', 'TxtFoldersButton', 'BtnScan', 'ImgLogo', 'BtnSettings', 'BtnHelp', 'BtnAbout', 'TxtCounts', 'PanelBusy', 'BarBusy', 'BtnCancel', 'TxtStatus',
                   'BtnClearSearch', 'TxtSearch', 'TxtSearchHint', 'TabAll', 'TabExtended', 'Tab12', 'TabRemix', 'TabDub', 'TabRadio',
                   'TxtShown', 'BtnPlay', 'BtnOpenFolder', 'BtnCheck', 'TxtCheck', 'BtnExport', 'MnuExport', 'MnuExportTab', 'MnuExportAll', 'MnuHtmlTab', 'MnuHtmlAll', 'ChkStrict',
                   'GridSongs', 'MnuSong', 'MnuPlay', 'MnuFolder', 'MnuCopy', 'MnuCheck', 'MnuIgnore', 'PanelWelcome', 'ImgBig', 'TxtWelcome', 'BtnWelcome', 'TxtEmpty',
                   'TxtNoDetails', 'PanelDetails', 'TxtDetSong', 'TxtDetArtist', 'TxtDetHave', 'LstVersions', 'BtnCheckOne', 'TxtOnline', 'LstOnline', 'LnkMusicBrainz') {
        $ui[$n] = $window.FindName($n)
        if (-not $ui[$n]) { throw "The window has no $n." }
    }
    $script:UI = $ui
    $ui.ImgLogo.Source = Get-AssetImage 'Extended-Mix-Finder.png'
    $ui.ImgBig.Source = $ui.ImgLogo.Source
    $script:TabButtons = @($ui.TabAll, $ui.TabExtended, $ui.Tab12, $ui.TabRemix, $ui.TabDub, $ui.TabRadio)
    $ui.ChkStrict.IsChecked = [bool]$script:Settings.StrictRadio
    $script:OnlineErrors = 0; $script:OnlineFound = 0; $script:OnlineSaved = 0; $script:ScanMissing = @()

    # Where the window was last (kept on screen).
    if ($script:Settings.Window -match '^(-?\d+),(-?\d+),(\d+),(\d+),([01])$') {
        $l = [double]$Matches[1]; $t = [double]$Matches[2]; $wd = [double]$Matches[3]; $ht = [double]$Matches[4]
        $vl = [Windows.SystemParameters]::VirtualScreenLeft; $vt = [Windows.SystemParameters]::VirtualScreenTop
        $vw = [Windows.SystemParameters]::VirtualScreenWidth; $vh = [Windows.SystemParameters]::VirtualScreenHeight
        if ($wd -ge $window.MinWidth -and $ht -ge $window.MinHeight -and $l + 100 -lt $vl + $vw -and $t + 50 -lt $vt + $vh -and $l + $wd -gt $vl + 100 -and $t -ge $vt - 10) {
            $window.WindowStartupLocation = 'Manual'
            $window.Left = $l; $window.Top = $t; $window.Width = [Math]::Min($wd, $vw); $window.Height = [Math]::Min($ht, $vh)
            if ($Matches[5] -eq '1') { $window.WindowState = 'Maximized' }
        }
    }

    # Tabs and search.
    foreach ($rb in $script:TabButtons) { $rb.Add_Checked({ param($s, $e) if ([string]$s.Tag -ne $script:Tab) { Invoke-Safely { Select-Tab ([string]$s.Tag) } } }) }
    $script:SearchTimer = New-Object Windows.Threading.DispatcherTimer
    $script:SearchTimer.Interval = [TimeSpan]::FromMilliseconds(280)
    $script:SearchTimer.Add_Tick({ $this.Stop(); Invoke-Safely { Update-View } })
    $ui.TxtSearch.Add_TextChanged({
            $has = [bool]$ui.TxtSearch.Text
            $ui.TxtSearchHint.Visibility = $(if ($has) { 'Collapsed' } else { 'Visible' })
            $ui.BtnClearSearch.IsEnabled = $has
            $script:SearchTimer.Stop(); $script:SearchTimer.Start()
        })
    $ui.TxtSearch.Add_PreviewKeyDown({ param($s, $e) if ($e.Key -eq 'Escape' -and $s.Text) { $s.Clear(); $e.Handled = $true } })
    $ui.BtnClearSearch.Add_Click({ $ui.TxtSearch.Clear(); [void]$ui.TxtSearch.Focus() })
    $ui.ChkStrict.Add_Click({ $script:Settings.StrictRadio = [bool]$ui.ChkStrict.IsChecked; Save-AppSetting; Invoke-Safely { Update-View } })

    # Top and bottom buttons.
    $ui.BtnFolders.Add_Click({ Invoke-Safely { if (Show-FoldersForm) { $script:Library.SetTracks([ExtMix.Cache]::Pick([ExtMix.Cache]::Load($script:CachePath), [string[]]@(Get-Folders))); Update-Library; Set-Status 'Music folders changed. Click Scan my music to read them.' } } })
    $ui.BtnScan.Add_Click({ Invoke-Safely { Start-Scan } })
    $ui.BtnWelcome.Add_Click({ Invoke-Safely { if ($ui.BtnWelcome.Tag -eq 'folders') { if (Show-FoldersForm) { Update-View; if (@(Get-Folders).Count) { Start-Scan } } } else { Start-Scan } } })
    $ui.BtnCancel.Add_Click({
            if ($script:ScanJob) { $script:ScanJob.Cancel = $true; Set-Status 'Stopping the scan...' }
            if ($script:OnlineJob) { $script:OnlineJob.Cancel = $true; Set-Status 'Stopping after the song being checked...' }
        })
    $ui.BtnSettings.Add_Click({ Invoke-Safely { Show-Settings } })
    $ui.BtnHelp.Add_Click({ Show-Help })
    $ui.BtnAbout.Add_Click({ Show-About -Owner $window })

    # The table and its buttons.
    $ui.GridSongs.Add_SelectionChanged({ Invoke-Safely { Update-Buttons; Update-Details } })
    $ui.GridSongs.Add_MouseDoubleClick({
            param($s, $e)
            $row = [Windows.Media.VisualTreeHelper]::GetParent($e.OriginalSource)
            while ($row -and -not ($row -is [Windows.Controls.DataGridRow])) { if ($row -is [Windows.Controls.Primitives.DataGridColumnHeader]) { return }; $row = [Windows.Media.VisualTreeHelper]::GetParent($row) }
            if ($row) { Invoke-Safely { Invoke-Play } }
        })
    $ui.GridSongs.Add_PreviewKeyDown({ param($s, $e) if ($e.Key -eq 'Return' -and (Get-Selected)) { $e.Handled = $true; Invoke-Safely { Invoke-Play } } })
    $ui.GridSongs.Add_ContextMenuOpening({
            param($s, $e)
            if (-not (Get-Selected)) { $e.Handled = $true; return }
            $ui.MnuIgnore.Header = if ($script:Tab -eq 'radio') { 'Not a match: hide this song from Radio edit only' } else { 'Not a match: count this file as an ordinary version' }
            $ui.MnuIgnore.IsEnabled = $script:Tab -eq 'radio' -or (Get-Selected).Kind -ne 'standard'
            $ui.MnuCheck.IsEnabled = -not ($script:OnlineJob -and -not $script:OnlineJob.Finished)
        })
    $ui.MnuPlay.Add_Click({ Invoke-Safely { Invoke-Play } })
    $ui.MnuFolder.Add_Click({ Invoke-Safely { Show-InFolder } })
    $ui.MnuCopy.Add_Click({ Invoke-Safely { Copy-SongName } })
    $ui.MnuCheck.Add_Click({ Invoke-Safely { Start-OnlineCheck @((Get-Selected).SongKey) } })
    $ui.MnuIgnore.Add_Click({ Invoke-Safely { Set-NotAMatch } })
    $ui.BtnPlay.Add_Click({ Invoke-Safely { Invoke-Play } })
    $ui.BtnOpenFolder.Add_Click({ Invoke-Safely { Show-InFolder } })
    $ui.BtnCheck.Add_Click({
            Invoke-Safely {
                if ($script:Tab -eq 'radio') { Start-OnlineCheck ([string[]]@($ui.GridSongs.Items | ForEach-Object { $_.SongKey })) -All }
                elseif (Get-Selected) { Start-OnlineCheck @((Get-Selected).SongKey) }
            }
        })
    $ui.BtnCheckOne.Add_Click({ Invoke-Safely { if (Get-Selected) { Start-OnlineCheck @((Get-Selected).SongKey) } } })
    $ui.BtnExport.Add_Click({ $ui.MnuExport.PlacementTarget = $ui.BtnExport; $ui.MnuExport.Placement = 'Top'; $ui.MnuExport.IsOpen = $true })
    $ui.MnuExportTab.Add_Click({ Invoke-Safely { Export-SongList } })
    $ui.MnuExportAll.Add_Click({ Invoke-Safely { Export-SongList -All } })
    $ui.MnuHtmlTab.Add_Click({ Invoke-Safely { Export-SongList -Html } })
    $ui.MnuHtmlAll.Add_Click({ Invoke-Safely { Export-SongList -All -Html } })
    $ui.LstVersions.Add_MouseDoubleClick({ Invoke-Safely { if ($ui.LstVersions.SelectedItem) { Invoke-Play $ui.LstVersions.SelectedItem } } })
    $ui.LnkMusicBrainz.Add_RequestNavigate({ param($s, $e) Start-Process $e.Uri.AbsoluteUri; $e.Handled = $true })

    $window.Add_PreviewKeyDown({
            param($s, $e)
            if ($e.Key -eq 'F1') { $e.Handled = $true; Show-Help }
            elseif ($e.Key -eq 'F' -and [Windows.Input.Keyboard]::Modifiers -eq 'Control') { $e.Handled = $true; [void]$ui.TxtSearch.Focus(); $ui.TxtSearch.SelectAll() }
        })

    # Background work is checked five times a second.
    $script:Timer = New-Object Windows.Threading.DispatcherTimer
    $script:Timer.Interval = [TimeSpan]::FromMilliseconds(200)
    $script:Timer.Add_Tick({ Invoke-Safely { Watch-Scan; Watch-Online } })

    $window.Add_ContentRendered({
            Invoke-Safely {
                Import-OnlineResult
                $folders = [string[]]@(Get-Folders)
                if ($folders.Count -and (Test-Path -LiteralPath $script:CachePath)) {
                    Set-Status 'Loading what was found last time...'
                    $window.Dispatcher.Invoke([Action] {}, 'Render')
                    $script:Library.SetTracks([ExtMix.Cache]::Pick([ExtMix.Cache]::Load($script:CachePath), $folders))
                    $script:Library.Analyse([string[]]@($script:Settings.IgnoredFiles))
                    Update-OnlineMark
                }
                $tab = if ($script:TabNames.Contains([string]$script:Settings.LastTab)) { [string]$script:Settings.LastTab } else { 'all' }
                Select-Tab $tab
                if (-not $folders.Count) { Set-Status 'Welcome! Pick the folders your music is in to begin.' }
                elseif ($script:Library.Tracks.Count) { Set-Status "Showing what was found on $($script:Settings.LastScan). Scan my music again after adding music." }
                else { Set-Status 'Click Scan my music to read your music folders.' }
                $script:Timer.Start()
                if ($env:EMF_TEST_HOOK) { . $env:EMF_TEST_HOOK }
            }
        })
    $window.Add_Closing({
            if ($script:ScanJob) { $script:ScanJob.Cancel = $true }
            if ($script:OnlineJob) { $script:OnlineJob.Cancel = $true }
            $b = $window.RestoreBounds
            if ($b.Width -gt 0 -and $b.Height -gt 0 -and -not [double]::IsInfinity($b.Width)) {
                $script:Settings.Window = '{0},{1},{2},{3},{4}' -f [int]$b.Left, [int]$b.Top, [int]$b.Width, [int]$b.Height, $(if ($window.WindowState -eq 'Maximized') { 1 } else { 0 })
            }
            Save-AppSetting
            if ($script:Online.Count) { Save-OnlineResult }
            $script:Timer.Stop()
        })
    if ($env:EMF_SELFTEST -and (Test-Path -LiteralPath $env:EMF_SELFTEST)) { . $env:EMF_SELFTEST }   # tests only (tools\Test-Start.ps1, not in the release)
    Write-AppLog "Started v$script:AppVersion from $script:ProgramDir"
    [void]$window.ShowDialog()
} catch {
    $inner = $_.Exception.InnerException
    $where = if ($inner -and $inner.ErrorRecord) { $inner.ErrorRecord.InvocationInfo.PositionMessage + ' ' + $inner.ErrorRecord.ScriptStackTrace } else { $_.InvocationInfo.PositionMessage }
    Write-AppLog "Error: $($_.Exception.Message) $where"
    [void](Show-AppMessage "$script:AppName couldn't start:`n`n$($_.Exception.Message)`n`nDetails are in $script:LogPath" -Owner $null)
    exit 1
}
