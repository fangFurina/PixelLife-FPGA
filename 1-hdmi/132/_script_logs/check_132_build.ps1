param([ValidatePattern('^132_[a-z][0-9]+_[0-9]+_seed[0-9]+(?:_(?:postopt|normalhold|eco[0-9]*))?$')][string]$Build='132_a1_04_seed276',
      [string]$SnapshotPath='', [switch]$RouteOnly)
$ErrorActionPreference='Stop'
$root=Split-Path $PSScriptRoot -Parent
$out=Join-Path $root "run_td/$Build"
$policy=Get-Content -Encoding utf8 -LiteralPath (Join-Path $PSScriptRoot 'release_policy_132.json') -Raw | ConvertFrom-Json
# SliceLimit 9300 = standing integration cap (user directive round 4, 2026-10-03);
# the 9500 RTC authorization was withdrawn with the sensor line on 2026-10-04.
# Provenance lives in release_policy_132.json (DecisionDate/Reason/PreviousSliceLimit).
if($policy.Project -ne '132' -or $policy.SliceLimit -ne 9600){throw 'Unexpected release policy (99 focus UI user-authorized cap9600)'}
$buildTagForPolicy=$Build -replace '_seed[0-9]+(?:_(?:postopt|normalhold|eco[0-9]*))?$',''
$effectiveSliceLimit=[int]$policy.SliceLimit
if($policy.BoardCandidateExceptions){
    $exception=$policy.BoardCandidateExceptions.PSObject.Properties[$buildTagForPolicy]
    if($exception){if($exception.Value.Build -and $exception.Value.Build -ne $Build){throw 'Candidate exception is for another build'};$effectiveSliceLimit=[int]$exception.Value.SliceLimit}
}
if($effectiveSliceLimit -gt [int]$policy.SliceCapacity -or $effectiveSliceLimit -lt 9300){throw 'Invalid candidate exception'}

$required=@('route.qor','timing.rpt','phy.area','source_manifest.json')
if(-not $RouteOnly){$required+='pic_sdram.bit'}
foreach($file in $required){
    if(-not(Test-Path -LiteralPath (Join-Path $out $file))){throw "Missing build artifact: $file"}
}
$qor=Get-Content -Encoding utf8 -LiteralPath (Join-Path $out 'route.qor') -Raw
$timing=Get-Content -Encoding utf8 -LiteralPath (Join-Path $out 'timing.rpt') -Raw
$m=[regex]::Match($qor,'#slices\s*\|\s*(\d+)')
if(-not $m.Success){throw 'Missing slice count'}
$slices=[int]$m.Groups[1].Value
if($slices -le 0 -or $slices -gt $effectiveSliceLimit){throw "Resource gate failed: $slices > $effectiveSliceLimit"}
foreach($kind in @('S','H')){
    $m=[regex]::Match($qor,"Num of violated $kind-EP\s*\|\s*(\d+)")
    if(-not $m.Success -or [int]$m.Groups[1].Value -ne 0){throw "Route violation count failed: $kind"}
}
if($timing -notmatch 'Confidence\s*:\s*Routed'){throw 'Expected routed timing report'}
foreach($name in @('SWNS','STNS','HWNS','HTNS')){
    $m=[regex]::Match($timing,"\b${name}:\s*(-?\d+\.\d+)ns")
    if(-not $m.Success -or [double]$m.Groups[1].Value -ne 0){throw "Timing gate failed: $name"}
}
if($timing -notmatch 'Period Check WNS:\s*0\.000ns'){throw 'Period gate failed'}
$clockRows=[regex]::Matches($timing,'(?m)^\s*clk\d+:\s+(\d+\.\d+)\s+\d+\s+(\w+)\s*$')
$expected=@{clk=50;sd_card_clk=50;video_clk=40;ext_mem_clk=125;ext_mem_clk_sft=125;tmds_clk=200}
if($clockRows.Count -ne 6){throw 'Expected six constrained clocks'}
if(@($clockRows | ForEach-Object {$_.Groups[2].Value} | Select-Object -Unique).Count -ne 6){throw 'Duplicate constrained clock'}
foreach($row in $clockRows){
    $name=$row.Groups[2].Value
    if(-not $expected.ContainsKey($name) -or [double]$row.Groups[1].Value -ne $expected[$name]){
        throw "Unexpected clock: $name"
    }
}
$snapshot=Join-Path $out 'source_snapshot'
if($SnapshotPath -ne '') {
    $snapshot=[IO.Path]::GetFullPath($SnapshotPath)
    $allowed=[IO.Path]::GetFullPath((Join-Path $root 'run_td'))+'\'
    if(-not $snapshot.StartsWith($allowed,[StringComparison]::OrdinalIgnoreCase)) {throw 'Snapshot must stay inside project run_td'}
}
$manifest=Get-Content -Encoding utf8 -LiteralPath (Join-Path $out 'source_manifest.json') -Raw | ConvertFrom-Json
foreach($entry in $manifest){
    if((Get-FileHash -LiteralPath (Join-Path $snapshot $entry.Path)).Hash -ne $entry.SHA256){
        throw "Compiled snapshot changed: $($entry.Path)"
    }
    if($entry.Path -eq 'pic_sdram.al'){
        # build_79.ps1 intentionally relocates only the Project Path attribute.
        $liveProject=[IO.File]::ReadAllText((Join-Path $root $entry.Path))
        $snapshotProject=[IO.File]::ReadAllText((Join-Path $snapshot $entry.Path))
        $projectTag=[regex]::Match($liveProject,'<Project\b[^>]*>')
        $pathAttribute=[regex]::Match($projectTag.Value,'\bPath="[^"]*"')
        if(-not $projectTag.Success -or -not $pathAttribute.Success){throw 'Invalid live Project metadata'}
        $updatedTag=$projectTag.Value.Substring(0,$pathAttribute.Index)+
            ('Path="'+$snapshot.Replace('\','/')+'"')+
            $projectTag.Value.Substring($pathAttribute.Index+$pathAttribute.Length)
        # Python reseed text I/O may normalize XML CRLF to LF. XML line endings
        # do not change attributes or registered inputs; no RTL normalization.
        $liveXml=$liveProject.Replace($projectTag.Value,$updatedTag).Replace("`r`n","`n")
        $snapshotXml=$snapshotProject.Replace("`r`n","`n")
        if($liveXml -cne $snapshotXml){
            throw 'Live project differs beyond the isolated snapshot Path'
        }
    }
    elseif((Get-FileHash -LiteralPath (Join-Path $root $entry.Path)).Hash -ne $entry.SHA256){
        throw "Live source differs from compiled snapshot: $($entry.Path)"
    }
}
[xml]$project=(Get-Content -Encoding utf8 -LiteralPath (Join-Path $snapshot 'pic_sdram.al') -Raw).Replace('UsedInP&R','UsedInP&amp;R')
$entries=@($project.Project.Source_Files.Verilog.File)
if($entries.Count -gt 65){throw 'Too many registered Verilog files'}
foreach($entry in $entries){
    if(-not(Test-Path -LiteralPath (Join-Path $snapshot $entry.Path))){throw "Missing source: $($entry.Path)"}
}
$bit=$null
if(-not $RouteOnly){
    $bit=Get-FileHash -LiteralPath (Join-Path $out 'pic_sdram.bit')
    if((Get-Item -LiteralPath $bit.Path).Length -le 0){throw 'Empty bitstream'}
}
$buildTag=$Build -replace '_seed[0-9]+(?:_(?:postopt|normalhold|eco[0-9]*))?$',''
& (Join-Path $PSScriptRoot 'check_132_identity.ps1') -BuildTag $buildTag
$result=[pscustomobject]@{
    Build=$Build;Slices=$slices;SliceLimit=$effectiveSliceLimit;PreviousSliceLimit=$policy.PreviousSliceLimit
    ClockDomains=6;Timing='zero violations';LiveSourceMatchesSnapshot=$true
    RegisteredVerilog=$entries.Count;SnapshotFiles=@($manifest).Count
    SHA256=$bit.Hash
    Scope='Build resource/timing/snapshot only; not simulation, board or publication approval'
}
$checkFile=if($RouteOnly){'pre_bit_check.json'}else{'build_check.json'}
$result | ConvertTo-Json | Set-Content -LiteralPath (Join-Path $out $checkFile) -Encoding ASCII
$result | Format-List
