$ErrorActionPreference='Stop'
$project=Split-Path $PSScriptRoot -Parent
$out=Join-Path $project 'run_td/verification/brightness20'
New-Item -ItemType Directory -Force $out | Out-Null
$tdHome=if($env:TD_HOME){$env:TD_HOME}else{'D:/Anlogic/TD_6.2.1_Engineer_6.2.168.116'}
$models=Join-Path $tdHome 'sim_release/eg4'
Push-Location $out
try {
    if(!(Test-Path work)){vlib work}
    vlog (Join-Path $project 'src/io/key_route.v') (Join-Path $project 'sim/control/tb_brightness20.v') (Join-Path $project 'src/osd/osd_subtitle.v') (Join-Path $models 'eg_phy_bram32k.v') (Join-Path $models 'eg_phy_glbl.v')
    if($LASTEXITCODE){throw 'Brightness test compile failed'}
    vsim -c tb_brightness20 glbl -do 'run -all; quit -f' -l brightness20.log
    $exitCode=$LASTEXITCODE
    $log=Get-Content brightness20.log -Raw
    if($exitCode -or $log -notmatch 'BRIGHTNESS20_PASS' -or $log -match '\*\* (Error|Fatal)'){
        throw 'Brightness test failed'
    }
}finally{Pop-Location}
