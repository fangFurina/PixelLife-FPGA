param([string]$BuildTag = '140_a1_04', [switch]$IdentityOnly)
$ErrorActionPreference = 'Stop'
$project = Split-Path $PSScriptRoot -Parent
& (Join-Path $project '_script_logs/check_140_identity.ps1') -BuildTag $BuildTag -IdentityOnly:$IdentityOnly

[xml]$definition = (Get-Content -LiteralPath (Join-Path $project 'pic_sdram.al') -Raw).Replace('UsedInP&R','UsedInP&amp;R')
$registered = @($definition.SelectNodes('/Project/Source_Files/*/File'))
$verilog = @($definition.SelectNodes('/Project/Source_Files/Verilog/File'))
if (!$registered.Count -or $verilog.Count -gt 65) { throw 'Invalid TD source registration count' }
foreach ($entry in $registered) {
    if (!(Test-Path -LiteralPath (Join-Path $project $entry.Path) -PathType Leaf)) {
        throw "Missing project input: $($entry.Path)"
    }
}
"140_PROJECT_INPUTS_PASS files=$($registered.Count) verilog=$($verilog.Count)"