param([switch]$ParentBehavior)
$ErrorActionPreference='Stop'
$project=Split-Path $PSScriptRoot -Parent
$out=Join-Path $project 'run_td/verification/scene_queue_140'
New-Item -ItemType Directory -Path $out -Force | Out-Null
$saved=Get-Location
function Run-SceneTest([string]$Lib,[string]$Tb,[string[]]$Files,[string]$Marker,[string[]]$Defines=@()){
 & vlib $Lib
 if($LASTEXITCODE -ne 0){throw 'vlib failed'}
 & vlog -work $Lib @Defines @Files
 if($LASTEXITCODE -ne 0){throw "Compile failed: $Tb"}
 $log=Join-Path $out ($Tb+$(if($ParentBehavior){'_parent'}else{'_final'})+'.log')
 & vsim -c -lib $Lib $Tb -do 'run -all; quit -f' -l $log
 if($LASTEXITCODE -ne 0){throw "Simulator failed: $Tb"}
 $text=Get-Content -LiteralPath $log -Raw
 if($text -notmatch [regex]::Escape($Marker)){throw "Missing PASS marker: $Tb"}
 if(!$ParentBehavior -and $text -cmatch '\bFAIL\b|\*\* (Error|Fatal)'){throw "Failed assertions: $Tb"}
}
try{
 Set-Location $out
 $scene=Join-Path $project 'src/control/four_bank_load.v'
 if($ParentBehavior){
  Run-SceneTest 'work_parent' 'tb_scene_queue_131' @((Join-Path $project 'sim/reference/four_bank_load_parent130.v'),(Join-Path $project 'sim/control/tb_scene_queue_131.v')) 'SCENE_QUEUE_131 FAIL errors=3' @('+define+BASELINE_130')
 }else{
  Run-SceneTest 'work_fixed' 'tb_scene_queue_131' @($scene,(Join-Path $project 'sim/control/tb_scene_queue_131.v')) 'SCENE_QUEUE_131 ALL PASS'
  Run-SceneTest 'work_focus_queue' 'tb_focus_scene_queue_131' @($scene,(Join-Path $project 'src/osd/osd_info.v'),(Join-Path $project 'sim/control/tb_focus_scene_queue_131.v')) 'FOCUS_SCENE_QUEUE_131 ALL PASS'
  Run-SceneTest 'work_scene_existing' 'tb_night_scene' @($scene,(Join-Path $project 'src/io/key_route.v'),(Join-Path $project 'sim/control/tb_night_scene.v')) 'NIGHT_SCENE errors=0'
  Run-SceneTest 'work_audio_existing' 'tb_aud_scene_probe' @($scene,(Join-Path $project 'sim/control/tb_aud_scene_probe.v')) 'TB_AUD_SCENE_PROBE ALL PASS'
  'SCENE_QUEUE_FOUR_TESTS_PASS'
 }
}finally{Set-Location $saved}
