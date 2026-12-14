<#
.SYNOPSIS
    Draws Weather and Clock Widget's icon: a white clock face with a sun behind it, on a solid rounded tile in the app's colour.

.DESCRIPTION
    Writes assets\Weather-And-Clock-Widget.ico (16, 20, 24, 32, 40, 48 and 64 pixels as bitmaps, each drawn at its own
    size so small ones stay sharp, and 256 pixels as PNG) and assets\Weather-And-Clock-Widget.png (256 pixels, for the
    README and About box). The tile fills the whole square, so the taskbar icon is full size and solid. Run it
    again with -Colour when the app's colour changes ($script:AccentColour in src\Weather-And-Clock-Widget.ps1).

.EXAMPLE
    .\tools\Make-Icon.ps1 -Colour '#7B4A2E'

.NOTES
    Copyright (c) 2026 Jason Rhodes - MIT licence (see LICENSE)
#>

#Requires -Version 5.1
[CmdletBinding()]
param(
    [ValidatePattern('^#[0-9A-Fa-f]{6}$')][string]$Colour = '#7B4A2E',
    [string]$OutDir = '',   # empty: the repo's assets folder
    [string]$Name = 'Weather-And-Clock-Widget'
)

$ErrorActionPreference = 'Stop'
if (-not $OutDir) { $OutDir = Join-Path (Split-Path -Parent (Split-Path -Parent $MyInvocation.MyCommand.Path)) 'assets' }
Add-Type -AssemblyName System.Drawing

function New-RoundRect([float]$X, [float]$Y, [float]$W, [float]$H, [float]$R) {
    $p = New-Object Drawing.Drawing2D.GraphicsPath
    $d = 2 * $R
    $p.AddArc($X, $Y, $d, $d, 180, 90); $p.AddArc($X + $W - $d, $Y, $d, $d, 270, 90)
    $p.AddArc($X + $W - $d, $Y + $H - $d, $d, $d, 0, 90); $p.AddArc($X, $Y + $H - $d, $d, $d, 90, 90); $p.CloseFigure()
    return $p
}

function New-IconImage([int]$Size) {
    $bmp = New-Object Drawing.Bitmap $Size, $Size, ([Drawing.Imaging.PixelFormat]::Format32bppArgb)
    $g = [Drawing.Graphics]::FromImage($bmp)
    $g.SmoothingMode = 'AntiAlias'; $g.InterpolationMode = 'HighQualityBicubic'; $g.PixelOffsetMode = 'HighQuality'
    $g.Clear([Drawing.Color]::Transparent)
    $base = [Drawing.ColorTranslator]::FromHtml($Colour)
    $top = [Drawing.Color]::FromArgb(255, [Math]::Min(255, $base.R + 26), [Math]::Min(255, $base.G + 26), [Math]::Min(255, $base.B + 26))
    # The tile: the whole square, rounded corners (less rounded when tiny, so the corners stay filled).
    $r = if ($Size -le 24) { $Size * 0.16 } else { $Size * 0.2 }
    $tile = New-RoundRect 0 0 $Size $Size $r
    $g.FillPath((New-Object Drawing.Drawing2D.LinearGradientBrush (New-Object Drawing.RectangleF 0, 0, $Size, $Size), $top, $base, 90.0), $tile)
    # A sun behind, top right (left out when tiny, where it would only blur).
    $sun = [Drawing.Color]::FromArgb(255, 255, 196, 52)
    if ($Size -ge 24) {
        $sr = $Size * 0.15; $sx = $Size * 0.69; $sy = $Size * 0.31
        $pen = New-Object Drawing.Pen $sun, ([float][Math]::Max(1.5, $Size * 0.04))
        $pen.StartCap = 'Round'; $pen.EndCap = 'Round'
        foreach ($a in 0, 45, 90, 135, 180, 225, 270, 315) {
            $t = $a * [Math]::PI / 180
            $g.DrawLine($pen, [float]($sx + [Math]::Cos($t) * $sr * 1.35), [float]($sy - [Math]::Sin($t) * $sr * 1.35), [float]($sx + [Math]::Cos($t) * $sr * 1.65), [float]($sy - [Math]::Sin($t) * $sr * 1.65))
        }
        $g.FillEllipse((New-Object Drawing.SolidBrush $sun), [float]($sx - $sr), [float]($sy - $sr), [float](2 * $sr), [float](2 * $sr))
    }
    # A white clock face with hands at ten past ten.
    $cr = $Size * $(if ($Size -lt 24) { 0.38 } else { 0.3 }); $cx = $Size * $(if ($Size -lt 24) { 0.5 } else { 0.43 }); $cy = $Size * $(if ($Size -lt 24) { 0.5 } else { 0.57 })
    $ink = [Drawing.Color]::FromArgb(255, [int]($base.R * 0.55), [int]($base.G * 0.55), [int]($base.B * 0.55))
    $g.FillEllipse([Drawing.Brushes]::White, [float]($cx - $cr), [float]($cy - $cr), [float](2 * $cr), [float](2 * $cr))
    $hp = New-Object Drawing.Pen $ink, ([float][Math]::Max(1.4, $Size * 0.055)); $hp.StartCap = 'Round'; $hp.EndCap = 'Round'
    $t = 60 * [Math]::PI / 180; $g.DrawLine($hp, [float]$cx, [float]$cy, [float]($cx + [Math]::Cos($t) * $cr * 0.62), [float]($cy - [Math]::Sin($t) * $cr * 0.62))
    $t = 150 * [Math]::PI / 180; $g.DrawLine($hp, [float]$cx, [float]$cy, [float]($cx + [Math]::Cos($t) * $cr * 0.5), [float]($cy - [Math]::Sin($t) * $cr * 0.5))
    if ($Size -ge 32) {
        $tick = New-Object Drawing.Pen $ink, ([float][Math]::Max(1.0, $Size * 0.03))
        foreach ($a in 0, 90, 180, 270) { $t = $a * [Math]::PI / 180; $g.DrawLine($tick, [float]($cx + [Math]::Cos($t) * $cr * 0.78), [float]($cy - [Math]::Sin($t) * $cr * 0.78), [float]($cx + [Math]::Cos($t) * $cr * 0.9), [float]($cy - [Math]::Sin($t) * $cr * 0.9)) }
    }
    $g.Dispose()
    return $bmp
}

function Get-DibBytes([Drawing.Bitmap]$Bmp) {
    <# A 32-bit bitmap .ico entry (BITMAPINFOHEADER, bottom-up BGRA rows, then the AND mask). #>
    $s = $Bmp.Width
    $ms = New-Object IO.MemoryStream; $w = New-Object IO.BinaryWriter $ms
    $w.Write([uint32]40); $w.Write([int32]$s); $w.Write([int32]($s * 2)); $w.Write([uint16]1); $w.Write([uint16]32)
    $w.Write([uint32]0); $w.Write([uint32]0); $w.Write([int32]0); $w.Write([int32]0); $w.Write([uint32]0); $w.Write([uint32]0)
    for ($y = $s - 1; $y -ge 0; $y--) { for ($x = 0; $x -lt $s; $x++) { $c = $Bmp.GetPixel($x, $y); $w.Write([byte]$c.B); $w.Write([byte]$c.G); $w.Write([byte]$c.R); $w.Write([byte]$c.A) } }
    $rowBytes = [int]([Math]::Ceiling($s / 32.0) * 4)
    for ($y = $s - 1; $y -ge 0; $y--) {
        $row = New-Object byte[] $rowBytes
        for ($x = 0; $x -lt $s; $x++) { if ($Bmp.GetPixel($x, $y).A -eq 0) { $row[[int][Math]::Floor($x / 8)] = $row[[int][Math]::Floor($x / 8)] -bor (0x80 -shr ($x % 8)) } }
        $w.Write($row)
    }
    $w.Flush()
    return , $ms.ToArray()
}

$sizes = 16, 20, 24, 32, 40, 48, 64, 256
$parts = foreach ($s in $sizes) {
    $img = New-IconImage $s
    if ($s -eq 256) {
        $ms = New-Object IO.MemoryStream
        $img.Save($ms, [Drawing.Imaging.ImageFormat]::Png)
        $img.Save((Join-Path $OutDir "$Name.png"), [Drawing.Imaging.ImageFormat]::Png)
        , $ms.ToArray()
    } else { , (Get-DibBytes $img) }
    $img.Dispose()
}
$out = New-Object IO.MemoryStream
$bw = New-Object IO.BinaryWriter $out
$bw.Write([uint16]0); $bw.Write([uint16]1); $bw.Write([uint16]$sizes.Count)
$offset = 6 + 16 * $sizes.Count
for ($i = 0; $i -lt $sizes.Count; $i++) {
    $s = $sizes[$i]; $len = $parts[$i].Length
    $bw.Write([byte]($s % 256)); $bw.Write([byte]($s % 256)); $bw.Write([byte]0); $bw.Write([byte]0)
    $bw.Write([uint16]1); $bw.Write([uint16]32); $bw.Write([uint32]$len); $bw.Write([uint32]$offset)
    $offset += $len
}
foreach ($p in $parts) { $bw.Write($p) }
$bw.Flush()
[IO.File]::WriteAllBytes((Join-Path $OutDir "$Name.ico"), $out.ToArray())
Write-Output "$Name.ico ($($sizes -join ', ') px) and $Name.png in $OutDir, colour $Colour"
