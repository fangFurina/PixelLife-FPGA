param([switch]$Render,[ValidateRange(0,2)][int]$Focus=1,[ValidateRange(-1,151)][int]$Frame=-1,[ValidateRange(0,151)][int]$First=0,[ValidateRange(1,151)][int]$Step=1)
$ErrorActionPreference='Stop'
$root=Split-Path $PSScriptRoot -Parent
. (Join-Path $PSScriptRoot 'modelsim_physical_rom.ps1')
$bram9=Join-Path $env:TD_HOME 'sim_release/eg4/eg_phy_bram.v'
$folder=if($Frame -ge 0){"ink_seal_final_focus_$Focus"}elseif($First -gt 0){'ink_seal_landing'}else{'ink_seal_final_motion'}
$work=Join-Path $root "run_td/menu140/$folder"
New-Item -ItemType Directory -Force -Path $work | Out-Null
if($Render -or $Frame -ge 0){
    $inputFile=Join-Path $root "run_td/menu140/preview_input_$Focus.hex"
    Copy-Item -LiteralPath $inputFile (Join-Path $work 'menu_input.hex')
}
Push-Location $work
try {
    if(!(Test-Path work)){ & vlib work }
    & vlog (Join-Path $root 'src/osd/osd_info.v') (Join-Path $root 'src/display/thumbnail_line_fetch.v') (Join-Path $root 'src/osd/font_rom_info.v') (Join-Path $root 'src/io/ir_nec_dec.v') (Join-Path $root 'sim/osd/tb_ink_menu_140.v') $bram9 *> compile.log
    if($LASTEXITCODE){throw 'Menu RTL compile failed'}
    [string[]]$capture=if($Frame -ge 0){@('+RENDER',"+FIRST=$Frame","+LAST=$Frame","+FOCUS=$Focus")}
                       elseif($Render){@('+RENDER',"+FIRST=$First","+STEP=$Step","+FOCUS=$Focus")}else{@()}
    & vsim -c tb_ink_menu_140 @capture -do 'run -all; quit -f' *> pixels.log
    if($LASTEXITCODE -or !(Select-String -Quiet -Path pixels.log -Pattern 'INK_MENU_140 PASS')){throw 'Menu RTL simulation failed. See pixels.log.'}
} finally {
    Pop-Location
}





