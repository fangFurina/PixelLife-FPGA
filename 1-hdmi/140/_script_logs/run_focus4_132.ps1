$ErrorActionPreference='Stop'
$root=Split-Path $PSScriptRoot -Parent
$out=Join-Path $root 'run_td/verification/focus4_140'
New-Item -ItemType Directory -Force -Path $out | Out-Null
foreach($f in Get-ChildItem (Join-Path $root 'sim/vectors/focus4') -Filter '*.gz'){
 $inputStream=[IO.File]::OpenRead($f.FullName);$gzip=[IO.Compression.GZipStream]::new($inputStream,[IO.Compression.CompressionMode]::Decompress);$outputStream=[IO.File]::Create((Join-Path $out $f.Name.Substring(0,$f.Name.Length-3)))
 try{$gzip.CopyTo($outputStream)}finally{$outputStream.Dispose();$gzip.Dispose();$inputStream.Dispose()}
}
$td=if($env:TD_HOME){$env:TD_HOME}else{'D:/Anlogic/TD_6.2.1_Engineer_6.2.168.116'}
Push-Location $out
try {
 & vlib work_focus4
 & vlog -work work_focus4 "$root/src/osd/osd_info.v" "$root/src/osd/font_rom_info.v" "$root/src/osd/osd_subtitle.v" "$root/src/io/ir_nec_dec.v" "$root/sim/control/tb_focus4_control_132.v" "$root/sim/osd/tb_focus4_pixels_132.v" "$root/sim/control/tb_ir_test9.v" "$root/sim/control/tb_focus_assembly.v" "$root/sim/control/focus_assembly_probe.v" "$td/sim_release/eg4/eg_phy_bram32k.v" "$td/sim_release/eg4/eg_phy_glbl.v"
 if($LASTEXITCODE){throw 'Focus4 compile failed'}
 foreach($tb in @('tb_focus4_control_132','tb_ir_test9','tb_focus_assembly','tb_focus4_pixels_132')){
  & vsim -c -lib work_focus4 $tb glbl -do 'run -all; quit -f' -l "$tb.log"
  $s=Get-Content "$tb.log" -Raw
  if($LASTEXITCODE -or $s -notmatch 'PASS' -or $s -cmatch '\*\* (Error|Fatal)|FAIL|TIMEOUT'){throw "Focus4 failed: $tb"}
 }
} finally {Pop-Location}
