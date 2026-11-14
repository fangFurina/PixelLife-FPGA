param([ValidateRange(0,2147483647)][int]$Seed=278,[string]$TDHome='', [switch]$GateOnly,
      [ValidateSet('high','routability','normal')][string]$RouteEffort='routability')
$ErrorActionPreference='Stop'
if($TDHome){$env:TD_HOME=$TDHome}
$project=Split-Path $PSScriptRoot -Parent
$originalLocation = Get-Location
try {
    & (Join-Path $project '_script_logs/build_137.ps1') -BuildTag 137_a1_02 -Seed $Seed -GateOnly:$GateOnly -GateAreaHigh -HoldFix -RouteEffort $RouteEffort
} finally {
    Set-Location $originalLocation
}
