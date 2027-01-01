$ErrorActionPreference='Stop'
$root=Split-Path $PSScriptRoot -Parent
$out=Join-Path $root 'run_td/verification/minus_reserve_140'
New-Item -ItemType Directory -Force -Path $out | Out-Null
foreach($file in Get-ChildItem (Join-Path $root 'sim/vectors/minus132') -Filter '*.gz'){
 $inputStream=[IO.File]::OpenRead($file.FullName)
 $gzip=[IO.Compression.GZipStream]::new($inputStream,[IO.Compression.CompressionMode]::Decompress)
 $outputStream=[IO.File]::Create((Join-Path $out $file.Name.Substring(0,$file.Name.Length-3)))
 try{$gzip.CopyTo($outputStream)}finally{$outputStream.Dispose();$gzip.Dispose();$inputStream.Dispose()}
}
$td=if($env:TD_HOME){$env:TD_HOME}else{'D:/Anlogic/TD_6.2.1_Engineer_6.2.168.116'}
Push-Location $out
try{
 & vlib work_minus_reserve
 & vlog -work work_minus_reserve "$root/src/boot/boot_media.v" "$root/src/osd/remote_help.v" "$root/sim/osd/interval_overlay_font_reference.v" "$root/sim/osd/tb_minus_rom_reserve132.v" "$root/sim/osd/tb_interval_reserved132.v" "$td/sim_release/eg4/eg_phy_bram32k.v" "$td/sim_release/eg4/eg_phy_glbl.v"
 if($LASTEXITCODE){throw 'Compile failed'}
 foreach($tb in @('tb_minus_rom_reserve132','tb_interval_reserved132')){
  & vsim -c -lib work_minus_reserve $tb glbl -do 'run -all; quit -f' -l "$tb.log"
  $s=Get-Content "$tb.log" -Raw
  if($LASTEXITCODE -or $s -notmatch 'PASS' -or $s -cmatch '\*\* (Error|Fatal)|FAIL|TIMEOUT'){throw "Minus verification failed: $tb"}
 }
}finally{Pop-Location}
