$ErrorActionPreference='Stop'
$root=Split-Path $PSScriptRoot -Parent
$out=Join-Path $root 'run_td/verification/key2_interval_140'
New-Item -ItemType Directory -Force -Path $out | Out-Null
Push-Location $out
try {
 & vlib work
 & vlog -work work "$root/src/io/key_input.v" "$root/src/io/key_route.v" "$root/src/io/ir_nec_dec.v" "$root/sim/io/tb_key2_interval.v"
 if($LASTEXITCODE){throw 'Compile failed'}
 & vsim -c -lib work tb_key2_interval -do 'run -all; quit -f' -l test.log
 $s=Get-Content test.log -Raw
 if($LASTEXITCODE -or $s -notmatch 'KEY2_INTERVAL_132 PASS' -or $s -match '\*\* (Error|Fatal)'){throw 'Simulation failed'}
} finally {Pop-Location}
