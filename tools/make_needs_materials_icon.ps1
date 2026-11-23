# make_needs_materials_icon.ps1 - the "building needs materials" marker icon (user request 2026-11-21: the base game's red
# hammer sign, ui/game/widgets/red_alert/images/red_alert.png, for a building that needs materials; the stock "!" stays
# for every other marker), made as patches\smod_add.txt says (gen:fit_png: fitted into the marker bubble's inside like
# the stock "!") by the shared generator launcher\src\SmodGen.cs - the same code tools\smod_patch.ps1 and the launcher
# use; deterministic. Kept for its -Check (the rebake script calls it) and -Preview; tools\smod_patch.ps1 -Check
# verifies every baked entry at once.
# The in-world marker is a billboard (horde shaders/billboard.shader): a 67x67 bubble (materials/thoughts/
# default_overlay.png) tinted with the player colour, with the 67x67 icon over it; only pixels inside the bubble show.
# Usage:
#   make_needs_materials_icon.ps1 -Smod <original stonehearth.smod> -Out <png>      write it; prints its SHA-256
#   make_needs_materials_icon.ps1 -Smod <original stonehearth.smod> -Check <patched stonehearth.smod | png>
#        regenerate and compare: "OK <sha256>" or "MISMATCH ...", exit code 1 on a mismatch
#   -Preview <png>: also a 6x picture of the marker as the game composes it (bubble in two player colours), next to the "!"
param([Parameter(Mandatory = $true)] [string] $Smod, [string] $Out = '', [string] $Check = '', [string] $Preview = '')
$ErrorActionPreference = 'Stop'
. "$PSScriptRoot\smod_gen_entry.ps1"
Invoke-GenEntry -Entry 'stonehearth/data/horde/materials/attention_overlay/needs_materials.png' -Smod $Smod -Out $Out -Check $Check -Quiet:([bool]$Preview)
$png = $script:GenBytes
if ($Preview) {
    # the shader: background = playerColor * bubble; rgb = mix(background, icon, icon.a); alpha = background alpha
    $w = 0; $h = 0
    $rgba = [ShExp.SmodGen]::DecodePng($png, [ref]$w, [ref]$h)
    $bubble = [ShExp.SmodGen]::DecodePng((Read-SmodEntry $Smod 'stonehearth/data/horde/materials/thoughts/default_overlay.png'), [ref]$w, [ref]$h)
    $bang = [ShExp.SmodGen]::DecodePng((Read-SmodEntry $Smod 'stonehearth/data/horde/materials/attention_overlay/alert.png'), [ref]$w, [ref]$h)
    Add-Type -AssemblyName System.Drawing
    $k = 6; $sheet = New-Object Drawing.Bitmap (67 * $k * 4 + 50), (67 * $k + 20)
    $g = [Drawing.Graphics]::FromImage($sheet); $g.Clear([Drawing.Color]::FromArgb(255, 70, 90, 60)); $g.InterpolationMode = 'NearestNeighbor'; $g.PixelOffsetMode = 'Half'
    $i = 0
    foreach ($pc in @(@(60, 120, 220), @(220, 200, 60))) { foreach ($fg in @($bang, $rgba)) {
        $m = New-Object Drawing.Bitmap 67, 67, ([Drawing.Imaging.PixelFormat]::Format32bppArgb)
        for ($p = 0; $p -lt 67 * 67; $p++) {
            $o = $p * 4; $fa = $fg[$o + 3] / 255.0
            $r = $bubble[$o] * $pc[0] / 255.0 * (1 - $fa) + $fg[$o] * $fa; $gg = $bubble[$o + 1] * $pc[1] / 255.0 * (1 - $fa) + $fg[$o + 1] * $fa; $bb = $bubble[$o + 2] * $pc[2] / 255.0 * (1 - $fa) + $fg[$o + 2] * $fa
            $m.SetPixel($p % 67, [Math]::Floor($p / 67), [Drawing.Color]::FromArgb($bubble[$o + 3], [int]$r, [int]$gg, [int]$bb)) }
        $g.DrawImage($m, (New-Object Drawing.Rectangle (10 + $i * (67 * $k + 10)), 10, (67 * $k), (67 * $k))); $m.Dispose(); $i++ } }
    $g.Dispose(); $sheet.Save($Preview, [Drawing.Imaging.ImageFormat]::Png); $sheet.Dispose()
    "preview $Preview (stock '!' and the new marker, two player colours, 6x)"
}
