param([string]$TDHome='')
$ErrorActionPreference='Stop'
if($TDHome){$env:TD_HOME=$TDHome}
$project=Split-Path $PSScriptRoot -Parent
$originalLocation=Get-Location
try{
 New-Item -ItemType Directory -Force (Join-Path $project 'run_td/verification') | Out-Null
 & (Join-Path $project '_script_logs/run_digit8_140.ps1')
 & (Join-Path $project '_script_logs/run_brightness20_140.ps1')
 & (Join-Path $project '_script_logs/run_ink_motion_140.ps1')
 & (Join-Path $project '_script_logs/run_140_baseline.ps1') -LogName baseline140_development.log
 if($LASTEXITCODE -ne 0){throw 'Baseline process failed'}
 Copy-Item -LiteralPath (Join-Path $project 'sim/baseline140_development.log') -Destination (Join-Path $project 'run_td/verification/baseline140_development.log') -Force
 & (Join-Path $project '_script_logs/run_test_card_submission.ps1')
 & (Join-Path $project '_script_logs/run_scene_queue_132.ps1')
 & (Join-Path $project '_script_logs/run_help_redesign_132.ps1')
 & (Join-Path $project '_script_logs/run_focus4_132.ps1')
 & (Join-Path $project '_script_logs/run_key2_interval132.ps1')
 & (Join-Path $project '_script_logs/run_minus_reserve_132.ps1')
}finally{Set-Location $originalLocation}
