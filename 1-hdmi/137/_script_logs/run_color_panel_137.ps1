$ErrorActionPreference = 'Stop'
$project = Split-Path $PSScriptRoot -Parent
$tdHome = if ($env:TD_HOME) { $env:TD_HOME } else { 'D:/Anlogic/TD_6.2.1_Engineer_6.2.168.116' }
$models = Join-Path $tdHome 'sim_release/eg4'
$out = Join-Path $project 'run_td/verification/color_panel'
New-Item -ItemType Directory -Path $out -Force | Out-Null
Push-Location $out
try {
    vlib work
    if ($LASTEXITCODE -ne 0) { throw 'Color panel library creation failed' }
    vlog (Join-Path $project 'src/io/ir_nec_dec.v') (Join-Path $project 'src/display/bright_contrast.v') (Join-Path $project 'sim/osd/tb_color_panel_control.v') (Join-Path $models 'eg_phy_mult18.v') (Join-Path $models 'eg_phy_glbl.v')
    if ($LASTEXITCODE -ne 0) { throw 'Color panel compile failed' }
    vsim -c tb_color_panel_control glbl -do 'run -all; quit -f' -l color_panel.log
    $simExit = $LASTEXITCODE
    $log = Get-Content -LiteralPath color_panel.log -Raw
    if ($simExit -ne 0 -or $log -notmatch 'COLOR_PANEL_CONTROL_PASS' -or $log -match '\*\* (Error|Fatal)') {
        throw 'Color panel simulation failed'
    }
} finally {
    Pop-Location
}
