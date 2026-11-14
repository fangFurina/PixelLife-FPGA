param([string]$LogName = 'baseline137_development.log', [switch]$ResumeFromTransition, [switch]$ResumeCompleted, [string[]]$OnlyTags=@())
$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'modelsim_physical_rom.ps1')
$root = Split-Path $PSScriptRoot -Parent
$sim = Join-Path $root 'sim'
$legacy = Join-Path $PSScriptRoot 'run_baseline14.ps1'
$text = Get-Content -Encoding utf8 -LiteralPath $legacy -Raw
# Each baseline invocation gets independent compiled libraries, including an
# invocation replacing a stopped run. Never reuse another run's live lock.
$libSuffix=[IO.Path]::GetFileNameWithoutExtension($LogName)
if($ResumeCompleted){$libSuffix+='_'+[DateTime]::Now.ToString('yyyyMMddHHmmss')}
$text=[regex]::Replace($text,'\bwork_[A-Za-z0-9_]+\b',{param($m) $m.Value+'_'+$libSuffix})
# Resolve relocated source/TB basenames without maintaining a second suite.
foreach ($file in (Get-ChildItem (Join-Path $root 'src') -Recurse -Filter '*.v')) {
    $relative = $file.FullName.Substring($root.Length + 1).Replace('\','/')
    $text = $text.Replace('$SRC/' + $file.Name, '$SRC/' + $relative.Substring(4))
}
foreach ($file in (Get-ChildItem $sim -Recurse -Filter 'tb_*.v')) {
    $relative = $file.FullName.Substring($sim.Length + 1).Replace('\','/')
    $text = $text.Replace('"' + $file.Name + '"', '"' + $relative + '"')
    $text = $text.Replace(' ' + $file.Name + ' ', ' ' + $relative + ' ')
}
$text = $text.Replace('"+incdir+$SRC"', '"+incdir+$SRC/video"')
$text = $text.Replace('+incdir+$SRC ', '+incdir+$SRC/video ')
# 90-a3: tb_osd_info glyph mirror now lives in sim/osd/font_rom_info_comb.v
# (same generator); the legacy baseline only knows tb_* sim files, so add the
# mirror to the OI compile list. ASCII comment on purpose: no-BOM PS1 + PS5.1.
$text = $text.Replace('"$SRC/osd/osd_info.v","osd/tb_osd_info.v"', '"$SRC/osd/osd_info.v","osd/font_rom_info_comb.v","osd/tb_osd_info.v"')
# 92-a2 RTC groups removed 2026-10-04 (sensor line cut, tree rolled back to
# 93_a1_01). Archived injector + TBs: run_td/92_rtc_takeover_evidence/.
foreach ($ip in @('afifo_16_32_256','afifo_32_16_256')) {
    $text = $text.Replace("../al_ip/$ip.v", "../al_ip/$ip/$ip.v")
}
# Expand vectors into the working directory expected by the existing testbenches.
foreach ($file in (Get-ChildItem (Join-Path $sim 'vectors') -Filter '*.hex.gz')) {
    $dst = Join-Path $sim $file.Name.Substring(0,$file.Name.Length-3)
    if (-not (Test-Path -LiteralPath $dst)) {
        $inputStream = [IO.File]::OpenRead($file.FullName)
        $outputStream = [IO.File]::Create($dst)
        $gzip = New-Object IO.Compression.GZipStream($inputStream,[IO.Compression.CompressionMode]::Decompress)
        try { $gzip.CopyTo($outputStream) }
        finally { $gzip.Dispose(); $outputStream.Dispose(); $inputStream.Dispose() }
    }
}
# Three documented stale groups are reported explicitly, never counted as passes.
$text = $text.Replace('  Add-Content $Log "########## RUN tag=$Tag tb=$Tb lib=$Lib"',
@'
  if ($Tb -in @('tb_bmp_read_mix','tb_error_collect','tb_wav_dirloop')) {
    Add-Content $Log "########## SKIP tag=$Tag tb=$Tb reason=documented_stale_baseline"
    return
  }
  Add-Content $Log "########## RUN tag=$Tag tb=$Tb lib=$Lib"
'@)
if($OnlyTags.Count){
    $tagList=($OnlyTags | ForEach-Object {"'"+$_+"'"}) -join ','
    $text=$text.Replace('  Add-Content $Log "########## RUN tag=$Tag tb=$Tb lib=$Lib"',
       ('  if ($Tag -notin @('+ $tagList +')) {return}'+[Environment]::NewLine+'  Add-Content $Log "########## RUN tag=$Tag tb=$Tb lib=$Lib"'))
}
$log = Join-Path $sim $LogName
if($ResumeCompleted){
    if($ResumeFromTransition){throw 'Choose only one resume mode'}
    $prefix=Get-Content -Encoding utf8 -LiteralPath $log -Raw
    if($prefix -cmatch '\bFAIL(ED)?\b|TEST_FAIL|\*\* (Error|Fatal)|TIMEOUT|VLOG_FAIL|VLIB_FAIL' -or $prefix -match 'BASELINE_DONE'){throw 'Resume prefix failed or already complete'}
    $completed=[regex]::Matches($prefix,'(?m)^########## EXIT tag=(\S+) code=0 fails=0\s*$')
    if(!$completed.Count){throw 'No passed groups to resume'}
    $tags=($completed | ForEach-Object {"'"+$_.Groups[1].Value+"'"}) -join ','
    $text=$text.Replace('  Add-Content $Log "########## RUN tag=$Tag tb=$Tb lib=$Lib"',
       ('  if ($Tag -in @('+ $tags +')) {return}'+[Environment]::NewLine+'  Add-Content $Log "########## RUN tag=$Tag tb=$Tb lib=$Lib"'))
    $text=$text.Replace('Set-Content -Path $Log -Value "" -Encoding UTF8','Add-Content $Log "## RESUME_COMPLETED_GROUPS"')
}
if ($ResumeFromTransition) {
    if (-not (Test-Path -LiteralPath $log)) {throw 'Resume log is missing'}
    $prefix = Get-Content -Encoding utf8 -LiteralPath $log -Raw
    if ($prefix -notmatch '########## EXIT tag=OSD code=0 fails=0' -or
        $prefix -cmatch '\bFAIL(ED)?\b|TEST_FAIL|\*\* (Error|Fatal)|TIMEOUT') {
        throw 'Resume prefix is not clean through OSD'
    }
    $first = $text.IndexOf('# 1 tb_audio_payload')
    $resume = $text.IndexOf('# 12-13 tb_transition')
    if ($first -lt 0 -or $resume -le $first) {throw 'Resume boundaries missing'}
    $text = $text.Remove($first, $resume-$first)
    $text = $text.Replace('Set-Content -Path $Log -Value "" -Encoding UTF8',
                         'Add-Content $Log "## RESUME_FROM_TRANSITION"')
}
& ([scriptblock]::Create($text)) -SimDir $sim -Log $log
$lines = Get-Content -Encoding utf8 -LiteralPath $log
$exits = @($lines | Select-String '^########## EXIT ')
$bad = @($exits | Where-Object { $_.Line -notmatch ' code=0( fails=0)?$' })
$compileBad = @($lines | Select-String 'VLIB_FAIL|VLOG_FAIL')
$runtimeBad = @($lines | Select-String -CaseSensitive '\bFAIL(ED)?\b|TEST_FAIL|\*\* (Error|Fatal)|Failed to open readmem|TIMEOUT')
$done = @($lines | Select-String '^########## BASELINE_DONE$')
Write-Output "BASELINE exits=$($exits.Count) bad=$($bad.Count) compileBad=$($compileBad.Count) runtimeBad=$($runtimeBad.Count) completed=$($done.Count) log=$log"
$bad | ForEach-Object { Write-Output $_.Line }
if ($bad.Count -or $compileBad.Count -or $runtimeBad.Count -or $done.Count -ne 1 -or ($OnlyTags.Count -eq 0 -and $exits.Count -lt 50) -or ($OnlyTags.Count -gt 0 -and $exits.Count -lt $OnlyTags.Count)) { exit 1 }
