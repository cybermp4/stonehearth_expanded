# make_needs_materials_effect.ps1 - the "building needs materials" marker effect (user request 2026-11-21; docs\world_markers.md),
# made as patches\smod_add.txt says (gen:replace: the game's own attention_effect.json with the hammer icon) by the shared
# generator launcher\src\SmodGen.cs - the same code tools\smod_patch.ps1 and the launcher use. Kept for its -Check, which
# the rebake script calls; tools\smod_patch.ps1 -Check verifies every baked entry at once.
# Usage:
#   make_needs_materials_effect.ps1 -Smod <original stonehearth.smod> -Out <json>        write it; prints its SHA-256
#   make_needs_materials_effect.ps1 -Smod <original stonehearth.smod> -Check <patched stonehearth.smod | json>
#        regenerate and compare: "OK <sha256>" or "MISMATCH ...", exit code 1 on a mismatch
param([Parameter(Mandatory = $true)] [string] $Smod, [string] $Out = '', [string] $Check = '')
$ErrorActionPreference = 'Stop'
. "$PSScriptRoot\smod_gen_entry.ps1"
Invoke-GenEntry -Entry 'stonehearth/data/effects/attention_effect/needs_materials_effect.json' -Smod $Smod -Out $Out -Check $Check
