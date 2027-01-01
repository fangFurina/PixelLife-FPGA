param([ValidateRange(0,2147483647)][int]$Seed=437,
      [ValidatePattern('^140_[a-z][0-9]+_[0-9]+$')][string]$BuildTag='140_a1_04',
      [switch]$GateOnly, [ValidateSet(1,2)][int]$PlaceStrategy=2,
      [switch]$GateAreaHigh,
      [switch]$GateTimingHigh,
      [switch]$HoldFix,
      [switch]$PlaceOpt,
      [switch]$PlacePostAuto,
      [switch]$LogicLevelOpt,
      [switch]$PlaceHigh,
      [ValidateRange(0,999999)][int]$PlaceMaxFanout=0,
      [switch]$PostRoute,
      [ValidateSet('high','routability','normal')][string]$RouteEffort='normal')
# HoldFix/PostRoute gate the 88-A2 T0 timing experiments in build_140.tcl
# (phys_opt -hold_fix pre-route / -post_route -mode reroute). Default flow
# unchanged when both absent.
$ErrorActionPreference='Stop'
$root=[IO.Path]::GetFullPath((Split-Path $PSScriptRoot -Parent))
if ((Split-Path $root -Leaf) -ne '140') { throw 'Project identity mismatch' }
& (Join-Path $root 'scripts/validate.ps1') -BuildTag $BuildTag -IdentityOnly
$suffix = if ($GateOnly) { '_gate' } else { '' }
$out=Join-Path $root "run_td/${BuildTag}_seed$Seed$suffix"
if(Test-Path -LiteralPath $out){throw "Existing output directory: $out"}
$snapshot=Join-Path $out 'source_snapshot'
New-Item -ItemType Directory -Force -Path (Join-Path $root 'run_td') | Out-Null
New-Item -ItemType Directory -Path $out | Out-Null
New-Item -ItemType Directory -Path $snapshot | Out-Null
foreach($item in @('src','constraints','al_ip','pic_sdram.al')){
    Copy-Item -LiteralPath (Join-Path $root $item) -Destination $snapshot -Recurse
}
# TD stores the project directory in the .al file. Keep the build copy pointed
# at its isolated snapshot instead of the editable 79 tree.
$projectFile=Join-Path $snapshot 'pic_sdram.al'
$projectText=[IO.File]::ReadAllText($projectFile)
$projectTag=[regex]::Match($projectText,'<Project\b[^>]*>')
if(-not $projectTag.Success){throw 'Project root metadata not found in snapshot .al'}
$pathAttribute=[regex]::Match($projectTag.Value,'\bPath="[^"]*"')
if(-not $pathAttribute.Success){throw 'Project Path metadata not found in snapshot .al'}
$snapshotPath=$snapshot.Replace('\','/')
$updatedTag=$projectTag.Value.Substring(0,$pathAttribute.Index)+
    ('Path="'+$snapshotPath+'"')+
    $projectTag.Value.Substring($pathAttribute.Index+$pathAttribute.Length)
$projectText=$projectText.Replace($projectTag.Value,$updatedTag)
[IO.File]::WriteAllText($projectFile,$projectText,[Text.UTF8Encoding]::new($false))
Get-ChildItem -LiteralPath $snapshot -Recurse -File | ForEach-Object {
    [pscustomobject]@{
        Path=$_.FullName.Substring($snapshot.Length+1)
        SHA256=(Get-FileHash -LiteralPath $_.FullName).Hash
    }
} | ConvertTo-Json -Depth 3 | Set-Content -LiteralPath (Join-Path $out 'source_manifest.json') -Encoding ASCII
$env:BUILD_140_TAG=$BuildTag
$env:BUILD_140_PWSH=(Get-Command pwsh -ErrorAction Stop).Source
$env:BUILD_140_STAGE=if($GateOnly){'gate'}else{'full'}
$env:BUILD_140_GATEAREAHIGH=if($GateAreaHigh){'1'}else{'0'}
$env:BUILD_140_GATETIMINGHIGH=if($GateTimingHigh){'1'}else{'0'}
$env:P6_SEED="$Seed"
$env:BUILD_140_PLACE_STRATEGY=[string]$PlaceStrategy
$env:BUILD_140_HOLDFIX=if($HoldFix){'1'}else{'0'}
$env:BUILD_140_PLACEROPT=if($PlaceOpt){'1'}else{'0'}
$env:BUILD_140_PLACEHIGH=if($PlaceHigh){'1'}else{'0'}
$env:BUILD_140_POSTAUTO=if($PlacePostAuto){'1'}else{'0'}
$env:BUILD_140_LOGICLEVEL=if($LogicLevelOpt){'1'}else{'0'}
if($PlaceMaxFanout -gt 0 -and $PlaceMaxFanout -lt 9){throw 'PlaceMaxFanout must be zero or at least9'}
$env:BUILD_140_MAXFANOUT=[string]$PlaceMaxFanout
$env:BUILD_140_POSTROUTE=if($PostRoute){'1'}else{'0'}
$env:BUILD_140_ROUTE_EFFORT=$RouteEffort
Set-Location (Join-Path $root 'run_td')
$log="$out.log"
if(-not $env:TD_HOME){$env:TD_HOME='D:/Anlogic/TD_6.2.1_Engineer_6.2.168.116'}
& (Join-Path $env:TD_HOME 'bin/td_commands_prompt.exe') ((Join-Path $PSScriptRoot 'build_140.tcl').Replace('\','/')) 2>&1 |
    Tee-Object -FilePath $log
if($LASTEXITCODE -ne 0){throw "TD failed: $LASTEXITCODE"}
$required=if($GateOnly){@('rtl.area','gate.area')}else{@('phy.area','route.qor','timing.rpt','pic_sdram.bit')}
foreach($file in $required){
    if(-not(Test-Path -LiteralPath (Join-Path $out $file))){throw "TD_NO_REPORT: $file"}
}
if($GateOnly){
    Get-Content -Encoding utf8 -LiteralPath (Join-Path $out 'gate.area') -TotalCount 38
    return
}
Get-Content -Encoding utf8 -LiteralPath (Join-Path $out 'route.qor')
Get-Content -Encoding utf8 -LiteralPath (Join-Path $out 'timing.rpt') -TotalCount 77
Get-FileHash -LiteralPath (Join-Path $out 'pic_sdram.bit')
& (Join-Path $PSScriptRoot 'check_140_build.ps1') -Build "${BuildTag}_seed$Seed"
# A successful tool exit is not publication approval. Review six clock domains,
# slice budget, simulations and bit identity before publishing to 000/.
