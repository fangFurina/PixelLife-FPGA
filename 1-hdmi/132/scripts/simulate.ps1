param([string]$TDHome='')
$ErrorActionPreference='Stop'
if($TDHome){$env:TD_HOME=$TDHome}
$project=Split-Path $PSScriptRoot -Parent
$originalLocation=Get-Location
try{
 & (Join-Path $PSScriptRoot 'validate.ps1')
 & (Join-Path $project '_script_logs/run_132_baseline.ps1') -LogName baseline132_submission.log
 if($LASTEXITCODE -ne 0){throw 'Baseline process failed'}
 Copy-Item -LiteralPath (Join-Path $project 'sim/baseline132_submission.log') -Destination (Join-Path $project 'run_td/verification/baseline132_submission.log') -Force
 & (Join-Path $project '_script_logs/run_test_card_submission.ps1')
 & (Join-Path $project '_script_logs/run_scene_queue_132.ps1')
 & (Join-Path $project '_script_logs/run_help_redesign_132.ps1')
 & (Join-Path $project '_script_logs/run_focus4_132.ps1')
 & (Join-Path $project '_script_logs/run_key2_interval132.ps1')
 & (Join-Path $project '_script_logs/run_minus_reserve_132.ps1')
}finally{Set-Location $originalLocation}
