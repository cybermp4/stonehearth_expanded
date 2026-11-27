# make_expanded_banner_logo.ps1 - the title screen logo with "EXPANDED" on the banner (user 2026-11-21: "we could use this
# but change the text to expanded", about the base game's unused stonehearth/ui/shell/title/images/
# stonehearth_logo_beta.png; "instead of sky blue the gradient can be #97ffdc").
# The beta logo (707x198) is the normal wordmark over a dark plate (#2b3647, rows 118-176, x 73-640, centre 356.5) that
# says "BETA": flat letters, cap height 38 px (rows 130-167), white down to 52 %, blending to light blue by 68 %, and a
# 3 px steel-blue drop under them (#556d91, last row #4a5f7e); no outline. This erases "BETA" (plate colour per row,
# taken from a clean column, rows 129-176; the H's foot ends at row 128) and draws "EXPANDED" the same way in the game's Grobold
# font, centred on the plate, with the lower colour -BottomColor.
# Output: %TEMP%\stonehearth_expanded_banner_logo\stonehearth_logo_expanded.png, for previews only. The game builds the same picture at
# run time from the player's own file (app.js App._shexpBannerLogo), so no Radiant art is shipped; keep the two in step.
# -Preview <png>: the logo on the title screen's sky colour, 1x and 2x.
# Usage: powershell -File make_expanded_banner_logo.ps1 -Smod <original stonehearth.smod> [-Preview out.png]
param([Parameter(Mandatory = $true)] [string] $Smod, [string] $Text = 'EXPANDED', [string] $BottomColor = '#97ffdc',
      [string] $Preview = '')
$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName System.Drawing
Add-Type -AssemblyName System.IO.Compression.FileSystem
$repo = Split-Path $PSScriptRoot -Parent
$tmp = Join-Path $env:TEMP 'stonehearth_expanded_banner_logo'; New-Item -ItemType Directory -Force $tmp | Out-Null
$out = Join-Path $tmp 'stonehearth_logo_expanded.png'

$zip = [IO.Compression.ZipFile]::OpenRead($Smod)
try {
    $ms = New-Object IO.MemoryStream; $s = $zip.GetEntry('stonehearth/ui/shell/title/images/stonehearth_logo_beta.png').Open(); $s.CopyTo($ms); $s.Close(); $ms.Position = 0
    $src = [Drawing.Bitmap]::new($ms)
    $ttf = Join-Path $tmp 'GROBOLD.ttf'
    [IO.Compression.ZipFileExtensions]::ExtractToFile($zip.GetEntry('stonehearth/ui/root/css/fonts/grobold/GROBOLD.ttf'), $ttf, $true)
} finally { $zip.Dispose() }
$logo = New-Object Drawing.Bitmap $src.Width, $src.Height, ([Drawing.Imaging.PixelFormat]::Format32bppArgb)
$g = [Drawing.Graphics]::FromImage($logo); $g.DrawImage($src, 0, 0, $src.Width, $src.Height); $g.Dispose()

# 1. erase BETA: rows 129-176 of its box take the plate colour of their row
# (the H's outline ends at row 128; row 129 is BETA's top edge blended with it into warm greys, so all of it goes)
$cleanX = 200
for ($y = 129; $y -le 176; $y++) {
    $plate = $src.GetPixel($cleanX, $y)
    for ($x = 290; $x -le 450; $x++) { $logo.SetPixel($x, $y, $plate) }
}

# 2. the word: Grobold, cap height 38, top row 130, centred on the plate
$pfc = New-Object Drawing.Text.PrivateFontCollection; $pfc.AddFontFile($ttf); $fam = $pfc.Families[0]
$fmt = [Drawing.StringFormat]::GenericTypographic
$path = New-Object Drawing.Drawing2D.GraphicsPath
$path.AddString($Text, $fam, [int][Drawing.FontStyle]::Regular, [single]100, (New-Object Drawing.PointF 0, 0), $fmt)
$b = $path.GetBounds()
$capTop = 130; $capH = 38; $centre = 356.5
$k = $capH / $b.Height
$m = New-Object Drawing.Drawing2D.Matrix
$m.Translate([single]($centre - $b.Width * $k / 2), [single]$capTop)
$m.Scale([single]$k, [single]$k)
$m.Translate([single](-$b.X), [single](-$b.Y))
$path.Transform($m)
$wb = $path.GetBounds()
$g = [Drawing.Graphics]::FromImage($logo)
$g.SmoothingMode = 'AntiAlias'; $g.PixelOffsetMode = 'HighQuality'; $g.CompositingQuality = 'HighQuality'
function Shifted($p, $dy) { $q = $p.Clone(); $t = New-Object Drawing.Drawing2D.Matrix; $t.Translate(0, [single]$dy); $q.Transform($t); $q }
$g.FillPath((New-Object Drawing.SolidBrush ([Drawing.ColorTranslator]::FromHtml('#4a5f7e'))), (Shifted $path 4))   # drop, last row
$g.FillPath((New-Object Drawing.SolidBrush ([Drawing.ColorTranslator]::FromHtml('#556d91'))), (Shifted $path 3))   # drop
$rect = New-Object Drawing.RectangleF ([single]$wb.X), ([single]$wb.Y), ([single][Math]::Max(1, $wb.Width)), ([single]$wb.Height)
$lg = New-Object Drawing.Drawing2D.LinearGradientBrush $rect, ([Drawing.Color]::White), ([Drawing.Color]::White), ([Drawing.Drawing2D.LinearGradientMode]::Vertical)
$cb = New-Object Drawing.Drawing2D.ColorBlend 4
$bottom = [Drawing.ColorTranslator]::FromHtml($BottomColor)
$cb.Colors = @([Drawing.Color]::White, [Drawing.Color]::White, $bottom, $bottom)
$cb.Positions = @([single]0, [single]0.52, [single]0.68, [single]1)
$lg.InterpolationColors = $cb
$g.FillPath($lg, $path)
$g.Dispose()
New-Item -ItemType Directory -Force (Split-Path $out) | Out-Null
$logo.Save($out, [Drawing.Imaging.ImageFormat]::Png)
"wrote $out ({0}x{1}); word {2:N0}x{3:N0} at x {4:N0}..{5:N0}, y {6:N0}..{7:N0}" -f $logo.Width, $logo.Height, $wb.Width, $wb.Height, $wb.X, ($wb.X + $wb.Width), $wb.Y, ($wb.Y + $wb.Height)

if ($Preview) {
    $pv = New-Object Drawing.Bitmap ($logo.Width * 3 + 60), ($logo.Height * 2 + 40)
    $pg = [Drawing.Graphics]::FromImage($pv); $pg.Clear([Drawing.Color]::FromArgb(0x6E, 0x9C, 0xC4)); $pg.InterpolationMode = 'NearestNeighbor'; $pg.PixelOffsetMode = 'Half'
    $pg.DrawImage($logo, 20, 20, $logo.Width, $logo.Height)
    $pg.DrawImage($src, 20, 20 + $logo.Height + 10, $src.Width, $src.Height)
    $pg.DrawImage($logo, (New-Object Drawing.Rectangle ($logo.Width + 40), 20, ($logo.Width * 2), ($logo.Height * 2)), (New-Object Drawing.Rectangle 0, 0, $logo.Width, $logo.Height), 'Pixel')
    $pg.Dispose(); $pv.Save($Preview, [Drawing.Imaging.ImageFormat]::Png); $pv.Dispose()
    "preview $Preview (new logo, the stock beta logo under it, new logo 2x)"
}
$logo.Dispose(); $src.Dispose()
