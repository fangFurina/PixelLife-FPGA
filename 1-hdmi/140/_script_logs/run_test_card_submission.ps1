$ErrorActionPreference='Stop'
$project=Split-Path $PSScriptRoot -Parent
if(-not $env:TD_HOME){$env:TD_HOME='D:/Anlogic/TD_6.2.1_Engineer_6.2.168.116'}
$vlib=(Get-Command vlib -CommandType Application).Source
$vlog=(Get-Command vlog -CommandType Application).Source
$vsim=(Get-Command vsim -CommandType Application).Source
$resultDir=Join-Path $project 'run_td/verification'
$workDir=Join-Path $resultDir 'special_work'
New-Item -ItemType Directory -Path $workDir -Force | Out-Null
$saved=Get-Location
try{
 Set-Location $workDir
 & $vlib work_card
 if($LASTEXITCODE -ne 0){throw 'Card vlib failed'}
 & $vlog -work work_card ("+incdir+"+(Join-Path $project 'src/video')) (Join-Path $project 'src/top.v') (Join-Path $project 'sim/video/tb_test_card_130.v')
 if($LASTEXITCODE -ne 0){throw 'Card compile failed'}
 $cardLog=Join-Path $resultDir 'test_card_submission.log'
 & $vsim -c -lib work_card tb_test_card_130 -do 'run -all; quit -f' -l $cardLog
 if($LASTEXITCODE -ne 0){throw 'Card simulator failed'}
 $cardText=Get-Content -LiteralPath $cardLog -Raw
 if($cardText -notmatch 'TEST_CARD_130 ALL PASS' -or $cardText -cmatch '\bFAIL(ED)?\b|\*\* (Error|Fatal)'){throw 'Card pixel assertions failed'}
 & $vlib work_audio
 $files=@((Join-Path $project 'al_ip/afifo_32_16_256/afifo_32_16_256.v'),(Join-Path $project 'src/hdmi_audio/hdmi_test_tone.v'))
 $files+=Get-ChildItem -LiteralPath (Join-Path $project 'src/audio') -Filter '*.v' | ForEach-Object {$_.FullName}
 $files+=@((Join-Path $project 'sim/reference/hdmi_audio_bridge_reference.v'),(Join-Path $project 'sim/audio/tb_test_card_audio_130.v'))
 foreach($name in @('eg_phy_bram32k.v','eg_phy_glbl.v','eg_phy_mult18.v')){$files+=Join-Path $env:TD_HOME "sim_release/eg4/$name"}
 & $vlog -work work_audio @files
 if($LASTEXITCODE -ne 0){throw 'Audio reference compile failed'}
 $audioLog=Join-Path $resultDir 'test_audio_submission.log'
 & $vsim -c -lib work_audio tb_test_card_audio_130 glbl -do 'run -all; quit -f' -l $audioLog
 if($LASTEXITCODE -ne 0){throw 'Audio simulator failed'}
 $audioText=Get-Content -LiteralPath $audioLog -Raw
 if($audioText -notmatch 'TEST_CARD_AUDIO_130 ALL PASS' -or $audioText -cmatch '\bFAIL(ED)?\b|\*\* (Error|Fatal)'){throw 'Audio source equivalence failed'}
 'TEST_CARD_SUBMISSION_TWO_TESTS_PASS'
}finally{Set-Location $saved}
