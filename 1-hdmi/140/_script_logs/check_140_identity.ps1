param(
    [ValidatePattern('^140_[a-z][0-9]+_[0-9]+$')]
    [string]$BuildTag = '140_a1_04',
    [switch]$IdentityOnly
)

$ErrorActionPreference = 'Stop'

if ($BuildTag -notmatch '^140_([a-z])([0-9]+)_([0-9]+)$') {
    throw "Invalid 140 build tag: $BuildTag"
}
$stageLetter = $Matches[1]
$stageNumber = $Matches[2]
$buildNumber = $Matches[3]
$banner = "140_${stageLetter}${stageNumber}_${buildNumber}"
$buildValue = [int]$buildNumber
$bitId = '40{0}{1}_{2:D4}' -f $stageLetter.ToUpper(), $stageNumber, $buildValue
$bitBanner = $bitId.Replace('_','')
$wireBanner = "40_${stageLetter}${stageNumber}_${buildNumber}"

$root = Split-Path $PSScriptRoot -Parent
$topPath = Join-Path $root 'src/top.v'
$reporterPath = Join-Path $root 'src/io/uart_status_reporter.v'
$uartTbPath = Join-Path $root 'sim/control/tb_four_bank.v'

$top = Get-Content -Encoding utf8 -LiteralPath $topPath -Raw
$reporter = Get-Content -Encoding utf8 -LiteralPath $reporterPath -Raw
$uartTb = Get-Content -Encoding utf8 -LiteralPath $uartTbPath -Raw
$bitPattern = "\.BIT_ID\s*\(\s*32'h$bitId\s*\)"
if ($top -notmatch $bitPattern) {
    throw "top.v BIT_ID does not match $bitId"
}
if ($top -notmatch "\.INTERACTIVE_BUILD\s*\(\s*1'b0\s*\)") {
    throw 'top.v must use the _a_ banner suffix for the 140 identity'
}
if ($reporter -notmatch '7''d1:\s+byte_of\s*=\s*THUMBNAIL_BUILD\s*\?\s*hexc\(BIT_ID\[27:24\]\)' -or
    $reporter -notmatch '7''d6:\s+byte_of\s*=\s*THUMBNAIL_BUILD\s*\?\s*hexc\(BIT_ID\[7:4\]\)' -or
    $reporter -notmatch '7''d7:\s+byte_of\s*=\s*THUMBNAIL_BUILD\s*\?\s*hexc\(BIT_ID\[3:0\]\)') {
    throw 'uart_status_reporter.v BIT_ID-derived banner mapping is missing'
}
if ($uartTb -notmatch ("\.BIT_ID\s*\(\s*32'h"+$bitId+"\s*\)")) { throw 'UART bench BIT_ID parameter must match production identity' }
if ($uartTb -notmatch [regex]::Escape("$wireBanner boot, bit=$bitBanner")) {
    throw 'tb_four_bank.v does not contain the expected 140 UART banner'
}
if ($uartTb -notmatch [regex]::Escape('FOUR_BANK_UART140 PASS')) {
    throw 'tb_four_bank.v is missing the 140 UART pass marker'
}

$identity = [pscustomobject]@{
    Status = '140_IDENTITY_PASS'
    BuildTag = $BuildTag
    Banner = $banner
    BitId = $bitId
    Top = $topPath
    Reporter = $reporterPath
    UartTest = $uartTbPath
}
if ($IdentityOnly) {
    $identity | Format-List
    return
}

$storage = Get-Content -Encoding utf8 -LiteralPath (Join-Path $root 'src/sd_card/sd_card_bmp.v') -Raw
$wavInstance = [regex]::Match($storage, '(?s)wav_scan\s*(?:#\s*\([^;]*?\))?\s+u_wavscan\s*\((.*?)\);')
if (-not $wavInstance.Success -or
    $wavInstance.Groups[1].Value -notmatch '\.tbl_tid\s*\(\s*fss_tbl_tid\s*\)') {
    throw 'Production WAV scanner must receive the FAT table theme ID'
}

# 77-a0 initial identity wiring preflight (a2-04 lesson: TB feeding is not assembly wiring).
# Both OSD layers must be gated by the user toggle & ~active_thumbnail in top, and
# osd_info must expose the en port it consumes.
$unifiedHud = $top -match 'unified_hud\s*#\(\.SHARED_FONT\(1\),\.HELP_META\(1\),\.CORNER_TOGGLE\(1\),\.BRIGHT_20\(1\),\.COMPACT\(1\),\.COVERAGE\(1\)\)\s+u_osd'
if($top -notmatch 'ir_keymap\s*#\(\.INTERVAL\(1\),\.HELP\(1\)' -or
   $top -notmatch '\.help_active\(help_blocked\)' -or
   $top -notmatch 'remote_help_control\s+u_help_control' -or
   $top -notmatch '\.key_toggle\(ir_osd_req\)' -or
   $top -notmatch '\.clear_sys\(reminder_c2\),\.clear_pix\(focus_rem_v2\)' -or
   $top -notmatch '\.frame_tick\(focus_frame\),\.blocked\(help_blocked\),\.active\(help_active\)' -or
   $top -notmatch 'remote_help_overlay\s*#\(\.FONT_SHARED\(1\),\.PREDECODE\(1\),\.META_SHARED\(1\),\.SHARED_LOCAL_FONT\(1\),\.APPROVED_LAYOUT\(1\),\.SHOW_COLOR_KEY\(0\)\)\s+u_help_overlay' -or
   $top -notmatch '\.av_in\(\{rgb_enc,phs,pvs,pde,px,py,aud_enc_strobe,aud_enc_l,aud_enc_r,aud_boost_v\}\)' -or
   $top -notmatch 'av_pipe<=\{color_panel_rgb,color_panel_av\};' -or
   $top -notmatch '\.mode\(help_active \? 3''d0:focus_mode\)'){
    throw '130 help control/modal AV assembly contract missing'
}
if($unifiedHud){
    if($top -notmatch '(?s)\.en\(osd_show_s2 & ~help_active & ~active_thumbnail & ~focus_select &\s*\(~\(focus_mode==3''d3 \|\| focus_mode==3''d2\) \| vpos_c\[9\]\) & ~fx_hide\)' -or
       $top -notmatch '\.theme\(active_bank\)' -or
       $top -notmatch '\.param_contrast\(bc_applied\[10\]\)') { throw 'Unified HUD assembly/frame-state wiring missing' }
    $legacyInfo=[regex]::Match($top,'(?s)u_osd_info\s*\((.*?)\);').Groups[1].Value
    foreach($pin in @('en','en_badge','en_brightness_badge')){
      if($legacyInfo -notmatch ('\.'+$pin+'\s*\(1''b0\)')){throw 'Legacy information must be disabled; menu ROM remains active'}
    }
}else{
foreach($instanceName in @('u_osd','u_osd_info')){
    $instance=[regex]::Match($top,"(?s)\b$instanceName\s*\((.*?)\);")
    $enablePattern = if($instanceName -eq 'u_osd') {
        '\.en\s*\(\s*(?:focus_mode!=3''d2 & )?osd_show_s2 & ~active_thumbnail & ~rain_scene & ~\(focus_select \|\| focus_mode==3''d3\)\s*\)'
    } else { '\.en\s*\(\s*(?:focus_mode!=3''d2 & )?osd_show_s2 & ~active_thumbnail & ~rain_scene & ~\(focus_select \|\| focus_mode==3''d3\)\s*\)' }
    if(-not $instance.Success -or
       $instance.Groups[1].Value -notmatch $enablePattern){
        throw "Production OSD enable wiring missing: $instanceName"
    }
}
}
$osdInfoSrc = Get-Content -Encoding utf8 -LiteralPath (Join-Path $root 'src/osd/osd_info.v') -Raw
if ($osdInfoSrc -notmatch 'input\s+wire\s+en\b' -or
    $osdInfoSrc -notmatch 'text_p1\s*<=\s*in_text\s*&&\s*en') {
    throw 'osd_info.v en port or pass-through mix is missing'
}
$subtitle=Get-Content -Encoding utf8 -LiteralPath (Join-Path $root 'src/osd/osd_subtitle.v') -Raw
foreach($flag in @('band','text')){
    if($subtitle -notmatch "${flag}_p1\s*<=\s*in_${flag}\s*&&\s*en"){
        throw "Subtitle enable gating missing: $flag"
    }
}

# 79-a1-05 mode-source + badge assembly preflight (judgement 39: TB feeding is
# not assembly wiring). SW1 must be fully released, the IR '#' request must own
# the mode flip in top, and the badge must ride osd_info with en_badge gated by
# ~active_thumbnail only (independent of the IR digit-2 master switch).
$keyInputSrc = Get-Content -Encoding utf8 -LiteralPath (Join-Path $root 'src/io/key_input.v') -Raw
if ($keyInputSrc -match '\.sw1_in|button_in\s*\(\s*sw1_in\s*\)' -or
    $keyInputSrc -notmatch 'input\s+wire\s+mode_audio') {
    throw 'key_input.v still carries SW1 debounce or mode port is not an input'
}
# 92-a4: standalone audio mode deleted (# re-bound to anim start/stop); the
# 79-a1-05 mode-flip preflight is superseded -- require the constant instead.
if ($top -notmatch 'wire\s+mode_audio\s*=\s*1''b0') {
    throw 'top.v mode_audio must be the 92-a4 constant zero (audio mode retired)'
}
if ($top -match 'ir_mode_req') {
    throw 'top.v still references retired ir_mode_req (92-a4)'
}
if($BuildTag -in @('93_a1_02','93_a1_03')){
    if($top -notmatch '\.poetry_en\s*\(\s*rain_scene\s*\)' -or $top -match 'ir_poetry_req|poetry_toggle|poetry_visible'){
        throw 'Rain poetry must follow hash/scene automatically, no digit-6 toggle'
    }
}
if($BuildTag -eq '93_a1_03'){
    if($top -notmatch '\.RAIN_AUDIO_LOOP\s*\(1\)' -or $top -notmatch '\.RAIN_LOOP\s*\(1\)' -or
       $top -notmatch '\.rain_loop_enable\s*\(dyn_active_sd2 && theme_active==2.d1 && theme_track_sel_valid\)'){
        throw 'Rain-only WAV repeat/poetry period wiring is missing'
    }
}
if (!$unifiedHud -and $top -notmatch '\.en_badge\s*\(\s*osd_show_s2 & ~active_thumbnail & ~rain_scene & ~\(focus_select \|\| focus_mode==3''d3\)\s*\)') {
    throw 'top.v osd_info en_badge must ride the digit-2 master switch'
}
if ($osdInfoSrc -notmatch 'input\s+wire\s+en_badge' -or
    $osdInfoSrc -notmatch 'badge_p1\s*<=\s*in_badge\s*&&\s*en_badge' -or
    $osdInfoSrc -match '\{1.b0,\s*rgb_p1\[23:1\]\}') {
    throw 'osd_info.v en_badge gating missing or a1-05 plate still present'
}
$fontRomSrc = Get-Content -Encoding utf8 -LiteralPath (Join-Path $root 'src/osd/font_rom_info.v') -Raw

# 90-a3: native 24x24 dual-port form + slot table (accepts the new "N=NAME"

# header form and the legacy "slot N (NAME)" comment form).

if ($fontRomSrc -notmatch 'output wire \[23:0\] glyph' -or

    $fontRomSrc -notmatch '\.addrb\(\{1.b1,addr\}\)' -or

    $fontRomSrc -notmatch 'slot\*24\+row') {

    throw 'font_rom_info.v is not the 90-a3 native 24x24 dual-port form'

}

foreach($pair in @(@('28','XIANG'),@('29','YIN'),@('30','PIN'))){

    if (($fontRomSrc -notmatch "$($pair[0])=$($pair[1])") -and

        ($fontRomSrc -notmatch [regex]::Escape("slot $($pair[0]) ($($pair[1]))"))){

        throw "font_rom_info.v slot $($pair[0]) ($($pair[1])) is missing"

    }

}
# 79-a1-07 carousel: IR digit-3 owns the mode flip, SW3 must be consumer-free,
# and the badge row 2 must ride osd_info with the dedicated glyph ROM.
if ($top -notmatch '\.car_req\s*\(\s*ir_car_req\s*\)') {
    throw 'top.v keymap car_req wiring is missing'
}
if ($top -notmatch 'ir_car_req && !carousel_manual' -or $top -notmatch 'else if \(interval_commit\) carousel_manual <= 1''b0' -or $top -notmatch '\.interval_allow\(interval_allow_c2 && !interval_block && carousel_manual\)') {
    throw '130 short3 editor-before-auto and auto-stop contract missing'
}
if ($top -notmatch "carousel_manual <= 1'b1;") {
    throw 'top.v carousel reset default must be manual (79-a1-08 user order)'
}
if ($top -match [regex]::Escape('.sw_mode(sw[2])')) {
    throw 'top.v still feeds sw[2] into the carousel player: SW3 must be released'
}
if ($top -notmatch '\.sw_mode\s*\(\s*carousel_manual\s*\)') {
    throw 'top.v carousel player must consume the carousel_manual flip-flop'
}
if ($top -notmatch '\.carousel_manual\s*\(\s*carousel_manual_v2\s*\)') {
    throw 'top.v osd_info carousel_manual 2FF wiring is missing'
}
$osdInfoSrc2 = Get-Content -Encoding utf8 -LiteralPath (Join-Path $root 'src/osd/osd_info.v') -Raw
if ($osdInfoSrc2 -notmatch 'input\s+wire\s+carousel_manual' -or
    $osdInfoSrc2 -notmatch 'badge2_p1\s*<=\s*in_badge2\s*&&\s*en_badge' -or
    $osdInfoSrc2 -notmatch "char_idx_b2" -or
    $osdInfoSrc2 -match 'font_rom_carousel') {
    throw 'osd_info.v badge row-2 (carousel) assembly is missing or second ROM is back'
}
$carRom = Get-Content -Encoding utf8 -LiteralPath (Join-Path $root 'src/osd/font_rom_info.v') -Raw
foreach($pair in @(@('32','ZI'),@('33','DONG'),@('34','QIE'),@('35','HUAN'),@('36','SHOU'))){
    if (($carRom -notmatch "$($pair[0])=$($pair[1])") -and
        ($carRom -notmatch [regex]::Escape("( $($pair[1]) "))){
        throw "font_rom_info.v carousel slot $($pair[1]) is missing"
    }
}

# Match the production connections exercised by the handover bench.
# This blocks a component-only green result with an untested top-level mux.
$assemblyTop=[regex]::Replace($top,'(?s)/\*.*?\*/|(?m)//[^\r\n]*','')
if($assemblyTop -notmatch '\.INK_MENU\(1\)' -or $assemblyTop -notmatch '\.INK_AUDIO\(0\)' -or
   $assemblyTop -notmatch '\.COLOR_PANEL\(0\)' -or $assemblyTop -match '\bu_color_gain\s*\(' -or
   $assemblyTop -notmatch '\{color_panel_rgb,color_panel_av\}<=color_input_av;'){
    throw '140 production ink menu or RGB bypass is missing'
}
if($BuildTag -eq '140_a1_01'){
    $card=[regex]::Match($assemblyTop,'(?s)\bu_test_card\s*\((.*?)\);').Groups[1].Value
    foreach($pin in @(
        '\.active\(test_tone_active\)', '\.de\(interval_av\[56\]\)',
        '\.x\(interval_av\[55:45\]\)', '\.y\(interval_av\[44:34\]\)',
        '\.normal_rgb\(interval_av\[82:59\]\)', '\.rgb\(test_card_rgb\)')){
        if($card -notmatch $pin){throw 'Test-card final RGB/coordinate assembly missing'}
    }
    $bridge=Get-Content -Encoding utf8 -LiteralPath (Join-Path $root 'src/audio/hdmi_audio_bridge.v') -Raw
    if($assemblyTop -notmatch '\.test_tone_active\(test_tone_active\)' -or
       $bridge -notmatch 'assign test_tone_active = tone_en && !boot_selected;'){
        throw 'Test-card selection must follow the existing pixel-domain audio owner'
    }
}
if($BuildTag -in @('130_a1_02','130_a1_03')){
    if($assemblyTop -notmatch '\.MEDIA_THEME_SWAP12\s*\(\s*1\s*\)' -or
       $storage -notmatch '\.MEDIA_THEME_SWAP12\s*\(\s*MEDIA_THEME_SWAP12\s*\)'){
        throw 'Existing-card media identity normalization missing in production'
    }
}
foreach($pair in @(
    @('u_scene_link','scene_lock','dyn_active'),
    @('u_scene_link','render_active','dyn_active_video'),
    @('u_scene_link','transition_visible','fx_visible'),
    @('u_scene_link','full_req','scene_full_req'),
    @('u_scene_link','full_pop','scene_full_pop'),
    @('u_scene_link','raster_ack','video_read_req_ack'),
    @('u_scaches','owner_m','dyn_owner_m2'),
    @('u_scaches','owner_p','dyn_active_px2'),
    @('u_night','grant_pix','night_grant_pix'),
    @('u_night','dyn_theme','2.d1'),
    @('u_scene','audio_only','aud_only_sel'),
    @('sd_card_bmp_m0','anim_theme','boot_loading \? 2.d0:2.d1'),
    @('u_scene','menu_resume','scene_menu_resume'),
    @('u_scene','night_selected','night_selected_sd'),
    @('u_theme','scene_on','theme_scene_soft'),
    @('u_theme_tail','scene','dyn_active_sd2 \|\| dyn_audio_sd2'),
    @('u_theme_tail','cancel','display_req_view \|\| display_busy \|\| focus_reminder \|\| theme_confirm_stb'),
    @('u_aud_bridge','soft_run','focus_scene_v2'),
    @('u_aud_bridge','soft_bypass','focus_rem_v2'),
    @('u_uart_rpt','sd_scene_status','scene_status_sd2'))){
    $instance=[regex]::Match($assemblyTop,"(?s)\b$($pair[0])\s*\((.*?)\);")
    if(-not $instance.Success -or
       $instance.Groups[1].Value -notmatch "\.$($pair[1])\s*\(\s*$($pair[2])\s*\)"){
        throw "Night production connection missing: $($pair[0]).$($pair[1])"
    }
}
if($top -notmatch '\.read_req\s*\(\s*fx_owner \? 1.b0 : scene_full_req\s*\)' -or
   $top -notmatch '\.read_en\s*\(\s*scene_full_pop\s*\)' -or
   $top -notmatch '\.SCENE_STATUS\s*\(\s*1.b1\s*\)' -or
   $top -notmatch '\.ir_action\s*\(\s*routed_ir_action\s*\)' -or
   $top -notmatch 'routed_ir_action=scene_menu_resume\s*\?\s*3.d2'){
    throw 'Night bridge restore/menu/status assembly mismatch'
}
if ($top -match 'sensor_shared_reader') {
    $sensorInstance = [regex]::Match($top, '(?s)sensor_shared_reader\s+#\(\.BRIGHT_20\(1\)\)\s+u_sensors\s*\((.*?)\);')
    if (-not $sensorInstance.Success) { throw 'Shared sensor production instance missing' }
    foreach ($pair in @(@('clk','clk'),@('rst_n','rst_sys_n'),
                        @('als_scl','als_scl'),@('als_sda','als_sda'),
                        @('th_scl','th_scl'),@('th_sda','th_sda'),
                        @('target','als_target'),@('temp_bcd','th_temp_bcd'),
                        @('hum_bcd','th_hum_bcd'),@('valid','th_valid'))) {
        if ($sensorInstance.Groups[1].Value -notmatch ('\.'+$pair[0]+'\s*\(\s*'+$pair[1]+'\s*\)')) {
            throw "Shared sensor assembly mismatch: $($pair[0])"
        }
    }
    $sensorSdc = Get-Content -Encoding utf8 -LiteralPath (Join-Path $root 'constraints/top.sdc') -Raw
    if ($sensorSdc -notmatch 'u_sensors/ac1 u_sensors/ad1' -or
        $sensorSdc -notmatch 'u_sensors/tc1 u_sensors/td1') {
        throw 'Shared sensor first-stage asynchronous target names missing'
    }
}
if($BuildTag -eq '105_a1_01'){
    $waveInstance=[regex]::Match($assemblyTop,'(?s)pcm_wave_vis\s*#\s*\(.*?\)\s+u_wave\s*\((.*?)\);')
    if(-not $waveInstance.Success -or $waveInstance.Groups[1].Value -notmatch '\.en\s*\(\s*wave_visible\s*\)'){
        throw '104-a1 waveform visibility gate is not connected to the production renderer'
    }
    $visibility=[regex]::Match($assemblyTop,'(?s)wire\s+wave_visible\s*=\s*(.*?);')
    foreach($signal in @('rain_scene','focus_scene_v2','obs_wav_active_v','focus_busy_v2','fx_hide','active_thumbnail')){
        if(-not $visibility.Success -or $visibility.Groups[1].Value -notmatch ('\b'+$signal+'\b')){
            throw "104-a1 waveform visibility guard missing: $signal"
        }
    }
}
# User removed standby in frozen129;130 inherits this. Guard against accidental reintroduction.
if($top -match 'remote_standby|rest_asleep|rest_request|stats_show|ir_mute_req' -or
   $top -notmatch 'av_pipe<=\{color_panel_rgb,color_panel_av\};') {throw 'Removed standby path reintroduced'}

# 131 production assembly: held focus start cannot be wired as a toggle pulse.
if($top -notmatch 'scene_start_latch\s+u_focus_scene_request' -or
   $top -notmatch '\.start_req\(focus_scene_start\)' -or
   $top -notmatch '\.leave_req\(scene_leave_req\)' -or
   $top -notmatch '\.load_failed\(anim_error!=8''d0 && !anim_busy\)'){
 throw '131 queued scene request assembly missing'
}
$sceneInstance=[regex]::Match($top,'(?s)night_scene_ctrl\s+u_scene\s*\((.*?)\);')
$animPin=[regex]::Match($sceneInstance.Groups[1].Value,'(?s)\.anim_req\((.*?)\),\.mode_req')
if(!$animPin.Success -or $animPin.Groups[1].Value -match 'focus_scene_start'){
 throw 'Focus start must not be part of scene toggle input'
}

# 132: physical KEY2 shares IR1, KEY4 commits one second before auto start.
if($top -notmatch '\.ir_tone_req\(ir_tone_req \|\| local_tone\)' -or
   $top -notmatch '\.local_start\(local_mode && carousel_manual\)' -or
   $top -notmatch 'local_board_keys #\(\.KEY2_EN\(1\)\)'){
 throw '132 KEY2/KEY4 production assembly missing'
}
$adc=Get-Content -LiteralPath (Join-Path $root 'constraints/top.adc') -Raw
if($adc -notmatch 'key2_n.*LOCATION = B2'){throw '132 KEY2 B2 constraint missing'}

if($top -match 'ir_test_timer_req' -or $top -notmatch "32'h$bitId"){throw '132 focus4 identity or released9 assembly failed'}

$identity | Format-List
