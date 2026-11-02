param([int]$Seed=276,[string]$TDHome='')
$ErrorActionPreference='Stop'
if($TDHome){$env:TD_HOME=$TDHome}
$project=Split-Path $PSScriptRoot -Parent
& (Join-Path $PSScriptRoot 'validate.ps1')
& (Join-Path $project '_script_logs/build_132.ps1') -BuildTag 132_a1_04 -Seed $Seed -GateAreaHigh -GateTimingHigh -HoldFix -RouteHigh
