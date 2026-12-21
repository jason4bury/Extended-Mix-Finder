<#
.SYNOPSIS
    Draws Extended & 12-inch Mix Finder's icon: a black 12-inch vinyl record on a solid turquoise tile.

.DESCRIPTION
    Writes assets\Extended-Mix-Finder.ico (16, 20, 24, 32, 40, 48, 64 and 256 pixels, each drawn at its own
    size so small ones stay sharp) and assets\Extended-Mix-Finder.png (256 pixels, for the README and About
    box). The tile fills the whole square, so the taskbar icon is full size and solid. Sizes up to 64 px are
    stored as plain 32-bit bitmaps, not PNG (Windows' taskbar can show small PNG entries blank or faint);
    256 px is PNG. Big sizes show grooves and "12" on the label; small ones just the record and its label.
    The colour is read from $script:AccentColour in src\Extended-Mix-Finder.ps1 unless -Colour is given.

.EXAMPLE
    .\tools\Make-Icon.ps1

.NOTES
    Copyright (c) 2026 Jason Rhodes - MIT licence (see LICENSE)
#>

#Requires -Version 5.1
[CmdletBinding()]
param(
    [ValidatePattern('^#[0-9A-Fa-f]{6}$')][string]$Colour,
    [string]$OutDir
)

$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent (Split-Path -Parent $MyInvocation.MyCommand.Path)
if (-not $OutDir) { $OutDir = Join-Path $root 'assets' }
if (-not $Colour) {
    $text = [IO.File]::ReadAllText((Join-Path $root 'src\Extended-Mix-Finder.ps1'))
    if ($text -match "AccentColour\s*=\s*'(#[0-9A-Fa-f]{6})'") { $Colour = $Matches[1] } else { $Colour = '#1AA39A' }
}
Add-Type -AssemblyName System.Drawing

function New-RoundRect([single]$X, [single]$Y, [single]$W, [single]$H, [single]$R) {
    $p = New-Object Drawing.Drawing2D.GraphicsPath
    $d = 2 * $R
    $p.AddArc($X, $Y, $d, $d, 180, 90); $p.AddArc($X + $W - $d, $Y, $d, $d, 270, 90)
    $p.AddArc($X + $W - $d, $Y + $H - $d, $d, $d, 0, 90); $p.AddArc($X, $Y + $H - $d, $d, $d, 90, 90); $p.CloseFigure()
    return $p
}

function Add-FittedText {
    <# Fills text into a box, scaled so its ink just fits, centred. #>
    param([Drawing.Graphics]$G, [string]$Text, [Drawing.RectangleF]$Box, [Drawing.Brush]$Brush)
    $fam = New-Object Drawing.FontFamily 'Segoe UI Black'
    $path = New-Object Drawing.Drawing2D.GraphicsPath
    $path.AddString($Text, $fam, [int][Drawing.FontStyle]::Regular, [single]100, (New-Object Drawing.PointF 0, 0), [Drawing.StringFormat]::GenericTypographic)
    $b = $path.GetBounds()
    $scale = [Math]::Min($Box.Width / $b.Width, $Box.Height / $b.Height)
    $m = New-Object Drawing.Drawing2D.Matrix
    $m.Translate([single]($Box.X + ($Box.Width - $b.Width * $scale) / 2), [single]($Box.Y + ($Box.Height - $b.Height * $scale) / 2))
    $m.Scale([single]$scale, [single]$scale)
    $m.Translate([single](-$b.X), [single](-$b.Y))
    $path.Transform($m)
    $G.FillPath($Brush, $path)
}

function New-IconImage([int]$Size) {
    $bmp = New-Object Drawing.Bitmap $Size, $Size, ([Drawing.Imaging.PixelFormat]::Format32bppArgb)
    $g = [Drawing.Graphics]::FromImage($bmp)
    $g.SmoothingMode = 'AntiAlias'; $g.InterpolationMode = 'HighQualityBicubic'; $g.PixelOffsetMode = 'HighQuality'
    $g.Clear([Drawing.Color]::Transparent)
    $s = [single]$Size
    $base = [Drawing.ColorTranslator]::FromHtml($Colour)
    $top  = [Drawing.Color]::FromArgb(255, [Math]::Min(255, $base.R + 34), [Math]::Min(255, $base.G + 34), [Math]::Min(255, $base.B + 30))
    $deep = [Drawing.Color]::FromArgb(255, [int]($base.R * 0.7), [int]($base.G * 0.7), [int]($base.B * 0.7))

    # The tile: the whole square, rounded corners (less rounded when tiny, so the corners stay filled).
    $r = if ($Size -le 24) { $s * 0.14 } else { $s * 0.2 }
    $brush = New-Object Drawing.Drawing2D.LinearGradientBrush (New-Object Drawing.RectangleF 0, 0, $s, $s), $top, $deep, 90.0
    $g.FillPath($brush, (New-RoundRect 0 0 $s $s $r))

    # The record: nearly as big as the tile.
    $c = $s / 2
    $rr = $s * $(if ($Size -le 24) { 0.44 } else { 0.41 })
    $vinyl = [Drawing.Color]::FromArgb(255, 18, 22, 24)
    $g.FillEllipse((New-Object Drawing.SolidBrush $vinyl), $c - $rr, $c - $rr, 2 * $rr, 2 * $rr)
    if ($Size -ge 32) {
        # Grooves: faint rings, and a soft shine across the top left.
        $pen = New-Object Drawing.Pen ([Drawing.Color]::FromArgb(70, 200, 230, 228)), ([single][Math]::Max(1, $s / 128))
        foreach ($f in 0.92, 0.82, 0.72, 0.62, 0.52) {
            $q = $rr * $f
            $g.DrawEllipse($pen, $c - $q, $c - $q, 2 * $q, 2 * $q)
        }
        $shine = New-Object Drawing.Pen ([Drawing.Color]::FromArgb(110, 255, 255, 255)), ([single]($s * 0.03))
        $q = $rr * 0.77
        $g.DrawArc($shine, $c - $q, $c - $q, 2 * $q, 2 * $q, 200, 50)
    }
    # The label, in the tile's colour, with the hole.
    $lr = $rr * $(if ($Size -le 24) { 0.46 } else { 0.42 })
    $g.FillEllipse((New-Object Drawing.SolidBrush $top), $c - $lr, $c - $lr, 2 * $lr, 2 * $lr)
    if ($Size -ge 48) {
        Add-FittedText $g '12"' (New-Object Drawing.RectangleF ($c - $lr * 0.62), ($c - $lr * 0.62), ($lr * 1.24), ($lr * 0.72)) ([Drawing.Brushes]::White)
        $hr = [Math]::Max(1.5, $lr * 0.11)
        $g.FillEllipse((New-Object Drawing.SolidBrush $vinyl), $c - $hr, ($c + $lr * 0.42) - $hr, 2 * $hr, 2 * $hr)
    } else {
        $hr = [Math]::Max(1.0, $lr * 0.22)
        $g.FillEllipse((New-Object Drawing.SolidBrush $vinyl), $c - $hr, $c - $hr, 2 * $hr, 2 * $hr)
    }
    $g.Dispose()
    return $bmp
}

function ConvertTo-IconDib([Drawing.Bitmap]$Bmp) {
    <# A plain 32-bit bitmap entry (BITMAPINFOHEADER, rows bottom-up, then an empty AND mask). #>
    $size = $Bmp.Width
    $rect = New-Object Drawing.Rectangle 0, 0, $size, $size
    $data = $Bmp.LockBits($rect, 'ReadOnly', ([Drawing.Imaging.PixelFormat]::Format32bppArgb))
    $stride = $size * 4
    $px = New-Object byte[] ($stride * $size)
    for ($y = 0; $y -lt $size; $y++) { [Runtime.InteropServices.Marshal]::Copy([IntPtr]($data.Scan0.ToInt64() + $y * $data.Stride), $px, $y * $stride, $stride) }
    $Bmp.UnlockBits($data)
    $mask = [int]([Math]::Ceiling($size / 32.0) * 4) * $size
    $ms = New-Object IO.MemoryStream; $w = New-Object IO.BinaryWriter $ms
    $w.Write([uint32]40); $w.Write([int32]$size); $w.Write([int32]($size * 2)); $w.Write([uint16]1); $w.Write([uint16]32)
    $w.Write([uint32]0); $w.Write([uint32]($px.Length + $mask)); $w.Write([int32]0); $w.Write([int32]0); $w.Write([uint32]0); $w.Write([uint32]0)
    for ($y = $size - 1; $y -ge 0; $y--) { $w.Write($px, $y * $stride, $stride) }
    $w.Write((New-Object byte[] $mask))
    $w.Flush()
    return , $ms.ToArray()
}

$sizes = 16, 20, 24, 32, 40, 48, 64, 256
$entries = foreach ($sz in $sizes) {
    $img = New-IconImage $sz
    if ($sz -eq 256) {
        $img.Save((Join-Path $OutDir 'Extended-Mix-Finder.png'), [Drawing.Imaging.ImageFormat]::Png)
        $ms = New-Object IO.MemoryStream
        $img.Save($ms, [Drawing.Imaging.ImageFormat]::Png)
        $bytes = $ms.ToArray()
    } else { $bytes = ConvertTo-IconDib $img }
    $img.Dispose()
    , $bytes
}
$out = New-Object IO.MemoryStream
$bw = New-Object IO.BinaryWriter $out
$bw.Write([uint16]0); $bw.Write([uint16]1); $bw.Write([uint16]$sizes.Count)
$offset = 6 + 16 * $sizes.Count
for ($i = 0; $i -lt $sizes.Count; $i++) {
    $sz = $sizes[$i]; $len = $entries[$i].Length
    $bw.Write([byte]($sz % 256)); $bw.Write([byte]($sz % 256)); $bw.Write([byte]0); $bw.Write([byte]0)
    $bw.Write([uint16]1); $bw.Write([uint16]32); $bw.Write([uint32]$len); $bw.Write([uint32]$offset)
    $offset += $len
}
foreach ($e in $entries) { $bw.Write($e) }
$bw.Flush()
[IO.File]::WriteAllBytes((Join-Path $OutDir 'Extended-Mix-Finder.ico'), $out.ToArray())
Write-Output "Extended-Mix-Finder.ico ($($sizes -join ', ') px) and Extended-Mix-Finder.png in $OutDir, colour $Colour"
