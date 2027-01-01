$ErrorActionPreference='Stop'
$project=Split-Path $PSScriptRoot -Parent
$out=Join-Path $project 'run_td/verification/help_focus4_140'
if(-not $env:TD_HOME){$env:TD_HOME='D:/Anlogic/TD_6.2.1_Engineer_6.2.168.116'}
New-Item -ItemType Directory -Path $out -Force | Out-Null
foreach($file in (Get-ChildItem (Join-Path $project 'sim/vectors/help132_focus4') -Filter '*.gz')){
 $dst=Join-Path $out $file.Name.Substring(0,$file.Name.Length-3)
 $fixtureInput=[IO.File]::OpenRead($file.FullName)
 $zip=[IO.Compression.GZipStream]::new($fixtureInput,[IO.Compression.CompressionMode]::Decompress)
 $fixtureOutput=[IO.File]::Create($dst)
 try{$zip.CopyTo($fixtureOutput)}finally{$fixtureOutput.Dispose();$zip.Dispose();$fixtureInput.Dispose()}
}
$vlib=(Get-Command vlib -CommandType Application).Source
$vlog=(Get-Command vlog -CommandType Application).Source
$vsim=(Get-Command vsim -CommandType Application).Source
$save=Get-Location
try {
 Set-Location $out
 & $vlib work_help
 if($LASTEXITCODE -ne 0){throw 'Help vlib failed'}
 & $vlog -work work_help (Join-Path $project 'src/osd/remote_help.v') (Join-Path $project 'src/osd/font_rom.v') (Join-Path $project 'src/osd/osd_subtitle.v') (Join-Path $project 'src/boot/boot_media.v') (Join-Path $project 'sim/osd/tb_help_redesign_131.v') (Join-Path $env:TD_HOME 'sim_release/eg4/eg_phy_bram32k.v') (Join-Path $env:TD_HOME 'sim_release/eg4/eg_phy_glbl.v')
 if($LASTEXITCODE -ne 0){throw 'Help compile failed'}
 & $vsim -c -lib work_help tb_help_redesign_131 glbl -do 'run -all; quit -f' -l help_pixels.log
 $log=Get-Content -LiteralPath 'help_pixels.log' -Raw
 if($LASTEXITCODE -ne 0 -or $log -notmatch 'HELP_REDESIGN_131 ALL PASS' -or $log -cmatch '\bFAIL\b|PIXEL_FAIL|\*\* (Error|Fatal)'){throw 'Help pixel/AV/font/palette verification failed'}
} finally {Set-Location $save}
