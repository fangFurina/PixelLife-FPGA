$ErrorActionPreference='Stop'
$project=[IO.Path]::GetFullPath((Split-Path $PSScriptRoot -Parent))
$manifest=Get-Content -LiteralPath (Join-Path $project 'docs/production_manifest.json') -Encoding utf8 -Raw | ConvertFrom-Json
foreach($entry in $manifest){
 $file=Join-Path $project $entry.Path
 if(-not(Test-Path -LiteralPath $file)){throw "Missing production input: $($entry.Path)"}
 if((Get-FileHash -LiteralPath $file).Hash -ne $entry.SHA256){throw "Production hash mismatch: $($entry.Path)"}
}
$al=[IO.File]::ReadAllText((Join-Path $project 'pic_sdram.al'))
$paths=[regex]::Matches($al,'<File\s+Path="([^"]+)"')
foreach($entry in $paths){
 if(-not(Test-Path -LiteralPath (Join-Path $project $entry.Groups[1].Value))){throw "Missing registered file: $($entry.Groups[1].Value)"}
}
foreach($dir in @('_script_logs','scripts')){
 foreach($file in (Get-ChildItem -LiteralPath (Join-Path $project $dir) -Filter '*.ps1')){
  $tokens=$null;$parseErrors=$null
  [Management.Automation.Language.Parser]::ParseFile($file.FullName,[ref]$tokens,[ref]$parseErrors) | Out-Null
  if($parseErrors.Count){throw "PowerShell syntax error: $($file.Name)"}
 }
}
$baseline=Get-Content -LiteralPath (Join-Path $project '_script_logs/run_132_baseline.ps1') -Raw
if($baseline -notmatch '\$legacy = Join-Path \$PSScriptRoot ''run_baseline14.ps1'''){throw 'Baseline must be self-contained'}
& (Join-Path $project '_script_logs/check_132_identity.ps1') -BuildTag 132_a1_04
$result=[pscustomobject]@{Status='SUBMISSION_CLOSURE_PASS';ProductionFiles=@($manifest).Count;RegisteredFiles=$paths.Count;Verilog=@($paths | Where-Object {$_.Groups[1].Value -match '\.v$'}).Count;SourceAndBitHashesMatch=$true}
$out=Join-Path $project 'run_td/verification'
New-Item -ItemType Directory -Path $out -Force | Out-Null
$result | ConvertTo-Json | Set-Content -LiteralPath (Join-Path $out 'submission_closure.json') -Encoding ASCII
$result | Format-List
