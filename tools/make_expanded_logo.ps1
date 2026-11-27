# Usage: powershell -File tools\make_expanded_logo.ps1  -> <Work>\expanded.png (+ preview under the real logo); then embed it
# as base64 at the end of patches\smod\stonehearth\ui\root\js\app.js (App._shexpExpandedPng).
# Render "EXPANDED" in the game's Grobold font with the Stonehearth logo's palette (orange/yellow fill, dark outline).
param([string]$Work = "$env:TEMP\stonehearth_expanded_logo", [string]$Text = 'EXPANDED', [int]$Size = 64)
New-Item -ItemType Directory -Force $Work | Out-Null; $Out = "$Work\expanded.png"; $Preview = "$Work\expanded_preview.png"
Add-Type -AssemblyName System.Drawing
Add-Type -AssemblyName System.IO.Compression.FileSystem
$ttf = "$Work\GROBOLD.ttf"
if (-not (Test-Path $ttf)) {
    $z = [IO.Compression.ZipFile]::OpenRead('C:\Dev\Stonehearth\stonehearth_expanded_smods\original\stonehearth.smod')
    try { [IO.Compression.ZipFileExtensions]::ExtractToFile($z.GetEntry('stonehearth/ui/root/css/fonts/grobold/GROBOLD.ttf'), $ttf, $true) } finally { $z.Dispose() }
}
$pfc = New-Object System.Drawing.Text.PrivateFontCollection
$pfc.AddFontFile($ttf)
$fam = $pfc.Families[0]
# measure the text path
$path = New-Object System.Drawing.Drawing2D.GraphicsPath
$fmt = [System.Drawing.StringFormat]::GenericTypographic
$path.AddString($Text, $fam, [int][System.Drawing.FontStyle]::Regular, [single]$Size, (New-Object System.Drawing.PointF 0, 0), $fmt)
$b = $path.GetBounds()
$pad = 14
$w = [int][Math]::Ceiling($b.Width + 2 * $pad); $h = [int][Math]::Ceiling($b.Height + 2 * $pad)
$m = New-Object System.Drawing.Drawing2D.Matrix
$m.Translate([single]($pad - $b.X), [single]($pad - $b.Y))
$path.Transform($m)
$bmp = New-Object System.Drawing.Bitmap $w, $h, ([System.Drawing.Imaging.PixelFormat]::Format32bppArgb)
$g = [System.Drawing.Graphics]::FromImage($bmp)
$g.SmoothingMode = [System.Drawing.Drawing2D.SmoothingMode]::AntiAlias
$g.PixelOffsetMode = [System.Drawing.Drawing2D.PixelOffsetMode]::HighQuality
$g.Clear([System.Drawing.Color]::Transparent)
$top = $pad; $bot = $h - $pad
# 1. outer dark outline (like the logo's near-black edge) + soft drop
$shadow = $path.Clone(); $sm = New-Object System.Drawing.Drawing2D.Matrix; $sm.Translate(0, 3); $shadow.Transform($sm)
$pen0 = New-Object System.Drawing.Pen ([System.Drawing.Color]::FromArgb(120, 0, 0, 0)), 12; $pen0.LineJoin = 'Round'
$g.DrawPath($pen0, $shadow)
$pen1 = New-Object System.Drawing.Pen ([System.Drawing.Color]::FromArgb(255, 0x1E, 0x06, 0x02)), 11; $pen1.LineJoin = 'Round'
$g.DrawPath($pen1, $path)
# 2. inner warm rim (the logo has a dark red-brown band inside the black edge)
$pen2 = New-Object System.Drawing.Pen ([System.Drawing.Color]::FromArgb(255, 0x8A, 0x2A, 0x05)), 5; $pen2.LineJoin = 'Round'
$g.DrawPath($pen2, $path)
# 3. vertical gradient fill: orange top -> bright yellow -> orange -> deep orange-red bottom
$rect = New-Object System.Drawing.RectangleF 0, ([single]$top), ([single]$w), ([single]($bot - $top))
$lg = New-Object System.Drawing.Drawing2D.LinearGradientBrush $rect, ([System.Drawing.Color]::White), ([System.Drawing.Color]::White), ([System.Drawing.Drawing2D.LinearGradientMode]::Vertical)
$cb = New-Object System.Drawing.Drawing2D.ColorBlend 5
$cb.Colors = @([System.Drawing.Color]::FromArgb(0xE8, 0x7A, 0x1E), [System.Drawing.Color]::FromArgb(0xFF, 0xD8, 0x3A), [System.Drawing.Color]::FromArgb(0xFF, 0xF0, 0x46), [System.Drawing.Color]::FromArgb(0xF3, 0x9C, 0x20), [System.Drawing.Color]::FromArgb(0xD8, 0x48, 0x08))
$cb.Positions = @([single]0, [single]0.28, [single]0.45, [single]0.7, [single]1)
$lg.InterpolationColors = $cb
$g.FillPath($lg, $path)
$g.Dispose()
$bmp.Save($Out, [System.Drawing.Imaging.ImageFormat]::Png)
# preview on a mid-tone background, under the real logo, for a visual check
$logoPng = "$Work\stonehearth_logo.png"
if (-not (Test-Path $logoPng)) { $z = [IO.Compression.ZipFile]::OpenRead('C:\Dev\Stonehearth\stonehearth_expanded_smods\original\stonehearth.smod'); try { [IO.Compression.ZipFileExtensions]::ExtractToFile($z.GetEntry('stonehearth/ui/shell/title/images/stonehearth_logo.png'), $logoPng, $true) } finally { $z.Dispose() } }
$logo = New-Object System.Drawing.Bitmap $logoPng
$pv = New-Object System.Drawing.Bitmap ([Math]::Max($logo.Width, $w) + 40), ($logo.Height + $h + 20)
$pg = [System.Drawing.Graphics]::FromImage($pv)
$pg.Clear([System.Drawing.Color]::FromArgb(0x5A, 0x7A, 0x9A))
$pg.DrawImage($logo, 20, 10, $logo.Width, $logo.Height)
$pg.DrawImage($bmp, [int](20 + ($logo.Width - $w) / 2), [int]($logo.Height - 6), $w, $h)
$pg.Dispose(); $pv.Save($Preview, [System.Drawing.Imaging.ImageFormat]::Png)
"expanded.png {0}x{1}, preview {2}" -f $w, $h, $Preview
