$ErrorActionPreference = 'Stop'
$project = Split-Path $PSScriptRoot -Parent
$tdHome = if ($env:TD_HOME) { $env:TD_HOME } else { 'D:/Anlogic/TD_6.2.1_Engineer_6.2.168.116' }
$models = Join-Path $tdHome 'sim_release/eg4'
$out = Join-Path $project 'run_td/verification/digit8'
New-Item -ItemType Directory -Path $out -Force | Out-Null
Push-Location $out
try {
    vlib work
    if ($LASTEXITCODE -ne 0) { throw 'Digit 8 library creation failed' }
    vlog (Join-Path $project 'src/io/ir_nec_dec.v') (Join-Path $project 'src/osd/osd_subtitle.v') (Join-Path $project 'sim/osd/tb_digit8_hud.v') (Join-Path $project 'sim/osd/tb_main_hud_140.v') (Join-Path $models 'eg_phy_bram32k.v') (Join-Path $models 'eg_phy_bram.v') (Join-Path $models 'eg_phy_glbl.v')
    if ($LASTEXITCODE -ne 0) { throw 'Digit 8 compile failed' }
    vsim -c tb_digit8_hud glbl -do 'run -all; quit -f' -l digit8.log
    $simExit = $LASTEXITCODE
    $log = Get-Content -LiteralPath digit8.log -Raw
    if ($simExit -ne 0 -or $log -notmatch 'DIGIT8_HUD PASS' -or $log -match '\*\* (Error|Fatal)') {
        throw 'Digit 8 simulation failed'
    }
    vsim -c tb_main_hud_140 glbl -do 'run -all; quit -f' -l main_hud.log
    $simExit = $LASTEXITCODE
    $log = Get-Content -LiteralPath main_hud.log -Raw
    if ($simExit -ne 0 -or $log -notmatch 'MAIN_HUD140 PASS' -or $log -match '\*\* (Error|Fatal)') {
        throw 'Main HUD simulation failed'
    }
} finally {
    Pop-Location
}
