# run_baseline14.ps1 -- Step0.2 full 19-TB baseline (PowerShell port of run_baseline14.sh)
# Usage: pwsh -File run_baseline14.ps1 <sim_dir> <log_name>
# Compiles exactly the file sets from the project run_*.do scripts. One TB per vsim.
# REBUILT 2026-09-11 (39 D14-S1): previous copy was destroyed by a bad edit; group
# list/tags recovered from 38's baseline38_auds1.log (19 EXIT tags) and file sets
# from 38/sim/run_baseline14.sh.
param(
  [Parameter(Mandatory=$true)][string]$SimDir,
  [Parameter(Mandatory=$true)][string]$Log
)

Set-Location $SimDir
Set-Content -Path $Log -Value "" -Encoding UTF8

# Big FAT32 card images and small test vectors may be stored gzipped (see
# _script_logs/sim_assets.ps1): expand any missing one before compiling/running
# the TBs that read them. 2026-09-18 slim round: ALL sim *.hex now live as
# .hex.gz (bare copies are regression leftovers), so the list covers every
# vector name that exists gzipped anywhere in 001..54.
foreach ($n in @(
  'fat32_img.hex','fat32_img_mix.hex','fat32_img_wav.hex','fat32_img_real.hex',
  'fat32_img_dirloop.hex',
  'MUSIC02_bands.hex','MUSIC02_peaks.hex','MUSIC02_samples.hex',
  'bmp_px_expect.hex','bmp_px_expect_mix.hex',
  'dec_bpp_bytes.hex','dec_bpp_px.hex','dec_comp_bytes.hex','dec_comp_px.hex',
  'dec_dib_bytes.hex','dec_dib_px.hex','dec_dim_bytes.hex','dec_dim_px.hex',
  'dec_fuse_bytes.hex','dec_fuse_px.hex','dec_off_bytes.hex','dec_off_px.hex',
  'dec_ok_bytes.hex','dec_ok_px.hex','dec_planes_bytes.hex','dec_planes_px.hex',
  'dec_real_bytes.hex','dec_real_px.hex','dec_reok_bytes.hex','dec_reok_px.hex',
  'dec_sig_bytes.hex','dec_sig_px.hex',
  'decay_bands.hex','decay_peaks.hex','decay_samples.hex',
  'silence_bands.hex','silence_peaks.hex','silence_samples.hex',
  'sine1k_bands.hex','sine1k_peaks.hex','sine1k_samples.hex',
  'sweep_bands.hex','sweep_peaks.hex','sweep_samples.hex',
  'theme_img.hex','theme_img_mixed.hex','theme_img_nodir.hex','theme_img_over.hex',
  'white_bands.hex','white_peaks.hex','white_samples.hex')) {
  if ((Test-Path ($n + '.gz')) -and -not (Test-Path $n)) {
    # FIX 2026-09-10: .NET file APIs resolve against the PROCESS CWD, NOT PowerShell's
    # Set-Location.  With relative names the source open silently failed while
    # [System.IO.File]::Create still made 0-byte files under the caller's CWD
    # (the workspace root!) -- project rule: always absolute paths for .NET APIs.
    $gzAbs  = (Resolve-Path ($n + '.gz')).Path
    $outAbs = Join-Path (Get-Location).Path $n
    $i = [System.IO.File]::OpenRead($gzAbs); $o = [System.IO.File]::Create($outAbs)
    $g = New-Object System.IO.Compression.GZipStream($i, [System.IO.Compression.CompressionMode]::Decompress)
    $g.CopyTo($o); $g.Close(); $o.Close(); $i.Close()
    Add-Content $Log ("## expanded " + $n)
  }
}

function Compile-Run {
  param([string]$Lib, [string]$Tag, [string[]]$Files)
  if (Test-Path $Lib) { & vdel -lib $Lib -all 2>&1 | Out-Null }
  & vlib $Lib 2>&1 | Add-Content $Log
  if ($LASTEXITCODE -ne 0) { Add-Content $Log "## $Tag VLIB_FAIL"; return }
  & vlog -work $Lib @Files 2>&1 | Add-Content $Log
  if ($LASTEXITCODE -ne 0) { Add-Content $Log "## $Tag VLOG_FAIL" }
}

function Run-Tb {
  # 53-S2a lesson (board-proven): ModelSim's exit code is 0 even when the TB's own
  # assertions failed.  The UART group printed 1285 "FAIL ..." lines and still
  # exited 0, so "count the tags and check code=0" reported a fake CLEAN and a
  # 7-bit truncation shipped to the board.  So: capture the run, count FAIL lines,
  # and stamp them on the EXIT line.  A group is only clean when code=0 AND fails=0.
  param([string]$Lib, [string]$Tb, [string]$Tag, [string]$GParam = "")
  Add-Content $Log "########## RUN tag=$Tag tb=$Tb lib=$Lib"
  $out = $null
  if ($GParam -eq "") {
    $out = & vsim -c -lib $Lib $Tb -do "run -all; quit -f" 2>&1
  } else {
    # 50-S2: optional -G override (e.g. "GBLIP_EN=1"). Single token, no spaces.
    $out = & vsim -c -lib $Lib "-$GParam" $Tb -do "run -all; quit -f" 2>&1
  }
  $out | Add-Content $Log
  $fails = ($out | Select-String -Pattern "(^|#\s*)FAIL|TEST_FAIL|: [1-9][0-9]* ERRORS").Count
  Add-Content $Log ("########## EXIT tag=" + $Tag + " code=" + $LASTEXITCODE + " fails=" + $fails)
}

$SRC = "../src"

# 1 tb_audio_payload
Compile-Run -Lib work_ap -Tag AP -Files @("+incdir+$SRC","$SRC/video_timing_data.v","$SRC/color_bar.v","$SRC/video_delay.v","$SRC/hdmi_audio/hdmi_test_tone.v","$SRC/hdmi_audio/hdmi_av_encoder.v","$SRC/hdmi_audio/hdmi_audio_packets.v","$SRC/hdmi_audio/hdmi_packet_assembler.v","$SRC/hdmi_audio/hdmi_audio_sample_packet.v","$SRC/hdmi_audio/hdmi_audio_info_frame.v","$SRC/hdmi_audio/hdmi_tmds_channel.v","tb_audio_payload.v")
Run-Tb -Lib work_ap -Tb tb_audio_payload -Tag AP

# 2 tb_av_chain
Compile-Run -Lib work_av -Tag AV -Files @("+incdir+$SRC","$SRC/video_timing_data.v","$SRC/color_bar.v","$SRC/video_delay.v","$SRC/hdmi_audio/hdmi_test_tone.v","$SRC/hdmi_audio/hdmi_av_encoder.v","$SRC/hdmi_audio/hdmi_audio_packets.v","$SRC/hdmi_audio/hdmi_packet_assembler.v","$SRC/hdmi_audio/hdmi_audio_sample_packet.v","$SRC/hdmi_audio/hdmi_audio_info_frame.v","$SRC/hdmi_audio/hdmi_tmds_channel.v","tb_av_chain.v")
Run-Tb -Lib work_av -Tb tb_av_chain -Tag AV

# 2b tb_hdmi_packets (46 S0: manual-alignment packet content checks, PKT)
Compile-Run -Lib work_pkt -Tag PKT -Files @("+incdir+$SRC","$SRC/video_timing_data.v","$SRC/color_bar.v","$SRC/video_delay.v","$SRC/hdmi_audio/hdmi_test_tone.v","$SRC/hdmi_audio/hdmi_av_encoder.v","$SRC/hdmi_audio/hdmi_audio_packets.v","$SRC/hdmi_audio/hdmi_packet_assembler.v","$SRC/hdmi_audio/hdmi_audio_sample_packet.v","$SRC/hdmi_audio/hdmi_audio_info_frame.v","$SRC/hdmi_audio/hdmi_tmds_channel.v","tb_hdmi_packets.v")
Run-Tb -Lib work_pkt -Tb tb_hdmi_packets -Tag PKT

# 3 tb_bmp_read (48-S5[B]: bmp_read needs the image-layer decoder when present)
$bmpfiles = @("$SRC/bmp_read.v","tb_bmp_read.v")
if (Test-Path "$SRC/image/bmp24_decoder.v") { $bmpfiles = @("$SRC/image/bmp24_decoder.v") + $bmpfiles }
# 59-S5: the reworked bmp_read TBs instantiate fat32_file_streamer (lives in
# fs/fat32_volume_scanner.v). Gated so older projects keep their lists.
if (Test-Path "$SRC/fs/fat32_volume_scanner.v") { $bmpfiles += "$SRC/fs/fat32_volume_scanner.v" }
Compile-Run -Lib work_bmp -Tag BMP -Files $bmpfiles
Run-Tb -Lib work_bmp -Tb tb_bmp_read -Tag BMP

# 4 tb_bmp_read_mix
$bmixfiles = @("$SRC/bmp_read.v","tb_bmp_read_mix.v")
if (Test-Path "$SRC/image/bmp24_decoder.v") { $bmixfiles = @("$SRC/image/bmp24_decoder.v") + $bmixfiles }
if (Test-Path "$SRC/fs/fat32_volume_scanner.v") { $bmixfiles += "$SRC/fs/fat32_volume_scanner.v" }   # 59-S5 同 BMP
Compile-Run -Lib work_bmix -Tag BMIX -Files $bmixfiles
Run-Tb -Lib work_bmix -Tb tb_bmp_read_mix -Tag BMIX

# 5-7 run_e4 trio
Compile-Run -Lib work_bc -Tag BC -Files @("+incdir+$SRC","$SRC/gamma_rom.v","$SRC/bright_contrast.v","tb_bright_contrast.v")
Run-Tb -Lib work_bc -Tb tb_bright_contrast -Tag BC
Compile-Run -Lib work_oi -Tag OI -Files @("+incdir+$SRC","$SRC/osd/font_rom_info.v","$SRC/osd/osd_info.v","tb_osd_info.v")
Run-Tb -Lib work_oi -Tb tb_osd_info -Tag OI
# 61-S2: same TB with the second status line lit (L1 stats-window guard +
# L2/L3 second-line pixel compares). Gated on the TB carrying the LINE2
# parameter so older projects are unaffected.
if ((Test-Path "tb_osd_info.v") -and ((Get-Content "tb_osd_info.v" -Raw) -match "parameter LINE2")) {
  Run-Tb -Lib work_oi -Tb tb_osd_info -Tag OI2 -GParam "GLINE2=1"
}
# 41-S3: sd_card_bmp instantiates period_cfg (carve-out when the project carries it)
$sw3files = @("+incdir+$SRC","$SRC/sd_card_bmp.v","$SRC/bmp_read.v","$SRC/wav_scan.v","$SRC/wav_parse.v","$SRC/nn_scale_write.v","$SRC/audio/wav_stream_player.v","$SRC/ax_debounce.v","$SRC/sd_card/sd_card_top.v","$SRC/sd_card/sd_card_cmd.v","$SRC/sd_card/sd_card_sec_read_write.v","$SRC/sd_card/spi_master.v","tb_sw3_mode.v")
if (Test-Path "$SRC/io/period_cfg.v") { $sw3files = @("+incdir+$SRC","$SRC/io/period_cfg.v") + ($sw3files | Select-Object -Skip 1) }
if (Test-Path "$SRC/image/bmp24_decoder.v") { $sw3files = $sw3files + @("$SRC/image/bmp24_decoder.v") }
# 53-S1: sd_card_bmp now instantiates the theme layer (fss + theme_select).  Without
# these two the SW3 group loads as a black box and ModelSim exits 12 ("missing
# dependency"), which is NOT a FAIL string -- 53-S1 hit exactly this and lost a
# regression pass because of it.  Gated on the files so 45/46/48/49/50/51/52 stay
# at their existing tag count.
if (Test-Path "$SRC/fs/fat32_volume_scanner.v") { $sw3files = $sw3files + @("$SRC/fs/fat32_volume_scanner.v") }
if (Test-Path "$SRC/fs/theme_select.v")          { $sw3files = $sw3files + @("$SRC/fs/theme_select.v") }
# 54-A1: once the control layer exists, tb_sw3_mode targets media_player_control
# (SW3 debounce + auto_mode moved out of sd_card_bmp), so the storage chain is no
# longer needed by this TB.  Older projects keep the original list/tag count.
if (Test-Path "$SRC/control/media_player_control.v") {
  $sw3files = @("+incdir+$SRC","$SRC/ax_debounce.v","$SRC/control/media_player_control.v","tb_sw3_mode.v")
}
Compile-Run -Lib work_sw3 -Tag SW3 -Files $sw3files
Run-Tb -Lib work_sw3 -Tb tb_sw3_mode -Tag SW3

# 9f (54-A1) tb_media_player_control -- carousel timebase / gating / recovery / D3
# probes.  This is the FIRST unit-level guard for the "3s becomes 6s" family
# (case-02 #6/#9 / case-08 / 51-F1 / 51-F2): until A1 the ms timebase lived
# inside sd_card_bmp and no TB could drive it alone.  Gated on the source file.
if ((Test-Path "$SRC/control/media_player_control.v") -and (Test-Path "tb_media_player_control.v")) {
  Compile-Run -Lib work_mctrl -Tag CTRL -Files @("$SRC/ax_debounce.v","$SRC/control/media_player_control.v","tb_media_player_control.v")
  Run-Tb -Lib work_mctrl -Tb tb_media_player_control -Tag CTRL
}

# 9g (54-A2) tb_sd_read_arbiter -- SD read-bus arbiter truth table (3-way priority
# mux + scan_start/aud_bus_ready grant lines, combinational, cycle-equivalent).
# Gated on the source file so earlier projects keep their tag count.
if ((Test-Path "$SRC/sd_card/sd_read_arbiter.v") -and (Test-Path "tb_sd_read_arbiter.v")) {
  Compile-Run -Lib work_arb -Tag ARB -Files @("$SRC/sd_card/sd_read_arbiter.v","tb_sd_read_arbiter.v")
  Run-Tb -Lib work_arb -Tb tb_sd_read_arbiter -Tag ARB
}

# 9i (54-A4b3) tb_auto_carousel -- AUTO-carousel full chain (control x bmp_read x real
# card image, mini-harness): trigger:load:commit must be 1:1 with zero errors.  Exists
# because the A4 board run showed 6s/every-other-eaten while every existing TB used
# MANUAL mode -- the auto path interaction had zero coverage.  Gated on the TB file.
if ((Test-Path "tb_auto_carousel.v") -and (Test-Path "$SRC/control/media_player_control.v")) {
  $acrfiles = @("+incdir+$SRC","$SRC/ax_debounce.v","$SRC/control/media_player_control.v","$SRC/sd_card/sd_read_arbiter.v","$SRC/sd_card_bmp.v")
  if (Test-Path "$SRC/image/bmp24_decoder.v") { $acrfiles += @("$SRC/image/bmp24_decoder.v") }
  # 54-A6-S1: sd_card_bmp now instantiates the live fss (4th bus consumer) --
  # without it this group exits 12 (missing dependency, NOT a FAIL string; same
  # trap as the 53-S1 note above).  Gated so older projects keep their lists.
  if (Test-Path "$SRC/fs/fat32_volume_scanner.v") { $acrfiles += @("$SRC/fs/fat32_volume_scanner.v") }
  $acrfiles += @("$SRC/bmp_read.v","$SRC/wav_scan.v","$SRC/wav_parse.v","$SRC/nn_scale_write.v","$SRC/audio/wav_stream_player.v","$SRC/sd_card/sd_card_top.v","$SRC/sd_card/sd_card_cmd.v","$SRC/sd_card/sd_card_sec_read_write.v","$SRC/sd_card/spi_master.v","tb_auto_carousel.v")
  Compile-Run -Lib work_acr2 -Tag ACAR -Files $acrfiles
  Run-Tb -Lib work_acr2 -Tb tb_auto_carousel -Tag ACAR
}

# 9h (54-A4) tb_media_video_pipeline -- display-chain integration layer: mock
# frame-read channel (req/ack + read_en-pop data fill) proves the pixel path
# flows and the boot-judgement chain releases.  This TB exists because the A4
# board run shipped a black-picture build: the read_en port direction was
# inverted and NO regression compiled the pipeline at all (39 groups, zero
# coverage).  Lesson: an integration layer must ship with its own TB the day
# it is created.  Gated on the source file so earlier projects are unaffected.
if ((Test-Path "$SRC/display/media_video_pipeline.v") -and (Test-Path "tb_media_video_pipeline.v")) {
  $mvpfiles = @("+incdir+$SRC","$SRC/video_timing_data.v","$SRC/color_bar.v","$SRC/video_delay.v","$SRC/transition/transition_ctrl.v","$SRC/transition/av_blend.v","$SRC/transition/grid_mask.v","$SRC/gamma_rom.v","$SRC/bright_contrast.v","$SRC/osd/font_rom.v","$SRC/osd/osd_subtitle.v","$SRC/osd/font_rom_info.v","$SRC/osd/font_rom_carousel.v","$SRC/osd/osd_info.v","$SRC/display/audio_band_energy.v","$SRC/display/audio_spectrum.v","$SRC/display/audio_wave_line.v","$SRC/boot/boot_intro.v","$SRC/boot/logo_rom.v","$SRC/display/media_video_pipeline.v","tb_media_video_pipeline.v")
  Compile-Run -Lib work_mvp2 -Tag MVP -Files $mvpfiles
  Run-Tb -Lib work_mvp2 -Tb tb_media_video_pipeline -Tag MVP
}

# 9j (54-A6-S0) tb_bmp_dirloop -- bmp_read root-dir CHAIN-CYCLE guard TB: synthetic
# card fat32_img_dirloop.hex (made by 54/_script_logs/make_fat32_dirloop.py) with
# FAT[2]=2 self-loop.  Reads keep flowing so the no-progress watchdog never fires;
# the step guard must close the enumeration via state_code 0xc.  Gated on TB + image.
if ((Test-Path "tb_bmp_dirloop.v") -and (Test-Path "fat32_img_dirloop.hex")) {
  # 54-A6-S2: TB now instantiates fss too (cyclic-card fss+bmp integration)
  $bdlfiles = @("$SRC/image/bmp24_decoder.v","$SRC/bmp_read.v","tb_bmp_dirloop.v")
  if (Test-Path "$SRC/fs/fat32_volume_scanner.v") { $bdlfiles += @("$SRC/fs/fat32_volume_scanner.v") }
  Compile-Run -Lib work_bdl -Tag BLOOP -Files $bdlfiles
  Run-Tb -Lib work_bdl -Tb tb_bmp_dirloop -Tag BLOOP
}

# 9k (54-A6-S0) tb_wav_dirloop -- wav_scan dir-chain-cycle guard TB (same cyclic card):
# without the guard scan_busy stays high forever = SD bus locked; must close with
# scan_done=1 and scan_guard=1 (new observation port).
if ((Test-Path "tb_wav_dirloop.v") -and (Test-Path "fat32_img_dirloop.hex")) {
  Compile-Run -Lib work_wdl -Tag WLOOP -Files @("$SRC/wav_scan.v","$SRC/wav_parse.v","tb_wav_dirloop.v")
  Run-Tb -Lib work_wdl -Tb tb_wav_dirloop -Tag WLOOP
}

# 9l (54-A6-S0) tb_fss_dirloop -- fss dir-chain-cycle guard TB (same cyclic card):
# closure must be tbl_done=1 with mnt_err=5 (ERR_CHAIN) and mnt_ok=1 (mount ok).
if ((Test-Path "tb_fss_dirloop.v") -and (Test-Path "fat32_img_dirloop.hex")) {
  Compile-Run -Lib work_fdl -Tag FLOOP -Files @("$SRC/fs/fat32_volume_scanner.v","tb_fss_dirloop.v")
  Run-Tb -Lib work_fdl -Tb tb_fss_dirloop -Tag FLOOP
}

# 8 tb_gate
Compile-Run -Lib work_gate -Tag GATE -Files @("$SRC/transition/transition_ctrl.v","tb_gate.v")
Run-Tb -Lib work_gate -Tb tb_gate -Tag GATE

# 9 tb_key4_gate
Compile-Run -Lib work_k4 -Tag K4 -Files @("+incdir+$SRC","$SRC/ax_debounce.v","$SRC/video_timing_data.v","$SRC/color_bar.v","$SRC/video_delay.v","$SRC/hdmi_audio/hdmi_test_tone.v","$SRC/hdmi_audio/hdmi_av_encoder.v","$SRC/hdmi_audio/hdmi_audio_packets.v","$SRC/hdmi_audio/hdmi_packet_assembler.v","$SRC/hdmi_audio/hdmi_audio_sample_packet.v","$SRC/hdmi_audio/hdmi_audio_info_frame.v","$SRC/hdmi_audio/hdmi_tmds_channel.v","$SRC/tmds_serializer.v","tb_key4_gate.v")
Run-Tb -Lib work_k4 -Tb tb_key4_gate -Tag K4

# 9b (45-S1) tb_key_route -- key routing matrix + seg mux mode.
# It was never named in this suite before; lesson from 43: a TB not named in the suite does not exist.
if (Test-Path "$SRC/key_route.v") {
  Compile-Run -Lib work_kr -Tag KEYR -Files @("$SRC/key_route.v","$SRC/seg_mux_mode.v","tb_key_route.v")
  Run-Tb -Lib work_kr -Tb tb_key_route -Tag KEYR
}

# 9c (45-S1) tb_ax_debounce -- debounce unit TB with DEFAULT params (N=20);
# it is the only guard for the 32->20 bit-width change (other TBs pass .N(32) explicitly).
if (Test-Path "tb_ax_debounce.v") {
  Compile-Run -Lib work_deb -Tag DEB -Files @("$SRC/ax_debounce.v","tb_ax_debounce.v")
  Run-Tb -Lib work_deb -Tb tb_ax_debounce -Tag DEB
}

# 9d (45-S2) tb_key_input -- key input layer unit TB (4 debouncers + event shaping
# + the R5 image-mode event gate). Gated on the source file like the other new groups.
if ((Test-Path "$SRC/key_input.v") -and (Test-Path "tb_key_input.v")) {
  Compile-Run -Lib work_kin -Tag KIN -Files @("$SRC/ax_debounce.v","$SRC/key_input.v","tb_key_input.v")
  Run-Tb -Lib work_kin -Tb tb_key_input -Tag KIN
}

# 10 tb_nn_scale
Compile-Run -Lib work_ns -Tag NS -Files @("$SRC/nn_scale_write.v","tb_nn_scale.v")
Run-Tb -Lib work_ns -Tb tb_nn_scale -Tag NS

# 11 tb_osd_subtitle
Compile-Run -Lib work_osd -Tag OSD -Files @("+incdir+$SRC","$SRC/osd/font_rom.v","$SRC/osd/osd_subtitle.v","tb_osd_subtitle.v")
Run-Tb -Lib work_osd -Tb tb_osd_subtitle -Tag OSD

# 12-13 tb_transition + tb_grid_mask (shared lib, separate vsim each)
Compile-Run -Lib work_tr -Tag TR -Files @("+incdir+$SRC","$SRC/transition/transition_ctrl.v","$SRC/transition/av_blend.v","$SRC/transition/grid_mask.v","tb_transition.v","tb_grid_mask.v")
Run-Tb -Lib work_tr -Tb tb_transition -Tag TR
Run-Tb -Lib work_tr -Tb tb_grid_mask -Tag TR2

# 14 tb_region_invariant (self-contained TB)
Compile-Run -Lib work_rinv -Tag RINV -Files @("tb_region_invariant.v")
Run-Tb -Lib work_rinv -Tb tb_region_invariant -Tag RINV

# 14b (36 D01) tb_boot_intro -- only in projects that carry the boot layer
if (Test-Path "$SRC/boot/boot_intro.v") {
  $bfiles = @()
  $bfiles += "$SRC/boot/boot_intro.v"
  if (Test-Path "$SRC/boot/logo_rom.v") { $bfiles += "$SRC/boot/logo_rom.v" }
  $bfiles += "tb_boot_intro.v"
  Compile-Run -Lib work_bintro -Tag BINTRO -Files $bfiles
  Run-Tb -Lib work_bintro -Tb tb_boot_intro -Tag BINTRO
}

# 15 (37 D04-S1) tb_fat32_scanner -- only in projects that carry the fs layer
if (Test-Path "$SRC/fs/fat32_volume_scanner.v") {
  $ffiles = @()
  $ffiles += "$SRC/fs/fat32_volume_scanner.v"
  $ffiles += "$SRC/bmp_read.v"
  if (Test-Path "$SRC/image/bmp24_decoder.v") { $ffiles += "$SRC/image/bmp24_decoder.v" }
  $ffiles += "$SRC/wav_scan.v"
  $ffiles += "$SRC/wav_parse.v"
  # 58-S4: tb_fat32_scanner stage-3 wires wav_scan to the file streamer through
  # sd_sector_service (module lives in sd_read_arbiter.v).  Gated so projects
  # without the arbiter file keep their compile list unchanged.
  if (Test-Path "$SRC/sd_card/sd_read_arbiter.v") { $ffiles += "$SRC/sd_card/sd_read_arbiter.v" }
  $ffiles += "tb_fat32_scanner.v"
  Compile-Run -Lib work_fss -Tag FSS -Files $ffiles
  Run-Tb -Lib work_fss -Tb tb_fat32_scanner -Tag FSS
}

# 16-18 (38 D09-S1) audio/WAV playback -- only in projects that carry the audio layer
if (Test-Path "$SRC/audio/wav_stream_player.v") {
  Compile-Run -Lib work_wsp -Tag WSP -Files @("$SRC/audio/wav_stream_player.v","tb_wav_stream_player.v")
  Run-Tb -Lib work_wsp -Tb tb_wav_stream_player -Tag WSP
}
if (Test-Path "$SRC/audio/audio_src_mux.v") {
  Compile-Run -Lib work_amux -Tag AMUX -Files @("$SRC/audio/audio_src_mux.v","tb_audio_src_mux.v")
  Run-Tb -Lib work_amux -Tb tb_audio_src_mux -Tag AMUX

  # 46-S1: contract adapter chain (selection layer + contract layer)
  # 49-S2: the chain TB instantiates wav_pcm_source when present (new source layer)
  $ctrfiles = @("$SRC/audio/audio_src_mux.v","$SRC/audio/pcm_contract_adapter.v")
  if (Test-Path "$SRC/audio/wav_pcm_source.v") { $ctrfiles = @("$SRC/audio/wav_pcm_source.v") + $ctrfiles }
  $ctrfiles += "tb_pcm_contract_adapter.v"
  Compile-Run -Lib work_ctr -Tag CTR -Files $ctrfiles
  Run-Tb -Lib work_ctr -Tb tb_pcm_contract_adapter -Tag CTR

  # 46-S2: audio bridge (tone + fifo + 2FF + mux + contract + tap probe, real async fifo)
  # 49-S2: bridge instantiates the third source / wav source / fade when present,
  # so the compile list grows with the project (conditional, 45/46/48 unaffected).
  $brgfiles = @("../al_ip/afifo_32_16_256.v","$SRC/hdmi_audio/hdmi_test_tone.v","$SRC/audio/audio_fifo_cdc.v","$SRC/audio/audio_src_mux.v","$SRC/audio/pcm_contract_adapter.v")
  if (Test-Path "$SRC/audio/pcm_media_tone.v") { $brgfiles += "$SRC/audio/pcm_media_tone.v" }
  if (Test-Path "$SRC/audio/wav_pcm_source.v") { $brgfiles += "$SRC/audio/wav_pcm_source.v" }
  if (Test-Path "$SRC/audio/sync_fade_gain.v") { $brgfiles += "$SRC/audio/sync_fade_gain.v" }
  if (Test-Path "$SRC/audio/pcm_switch_blip.v") { $brgfiles += "$SRC/audio/pcm_switch_blip.v" }
  $brgfiles += "$SRC/audio/hdmi_audio_bridge.v","tb_hdmi_audio_bridge.v"
  Compile-Run -Lib work_brg -Tag BRG -Files $brgfiles
  Run-Tb -Lib work_brg -Tb tb_hdmi_audio_bridge -Tag BRG
  # 50-S2: same TB with the switch-blip shelf lit (B8 blip window active).
  # Gated on the blip source file so 45/46/48 are unaffected.
  if (Test-Path "$SRC/audio/pcm_switch_blip.v") {
    Run-Tb -Lib work_brg -Tb tb_hdmi_audio_bridge -Tag BRG2 -GParam "GBLIP_EN=1"
  }
  # 61-S1: same TB with the soft-start lit (B4F fade-window guard: the first
  # 96 strobes after wav_active rises must be silent). Gated on the fade
  # source file so 45/46/48/60 are unaffected.
  if (Test-Path "$SRC/audio/sync_fade_gain.v") {
    Run-Tb -Lib work_brg -Tb tb_hdmi_audio_bridge -Tag BRG3 -GParam "GFADE_EN=1"
  }
}
if (Test-Path "$SRC/audio/audio_fifo_cdc.v") {
  Compile-Run -Lib work_afcdc -Tag AFCDC -Files @("../al_ip/afifo_32_16_256.v","$SRC/audio/audio_fifo_cdc.v","tb_audio_fifo_cdc.v")
  Run-Tb -Lib work_afcdc -Tb tb_audio_fifo_cdc -Tag AFCDC
}

# ---- 61-S1 soft-start unit TB (NEW) ------------------------------------------
# Play-start soft ramp (003/49 sync_fade_gain counterpart). Both top modules in
# one file (FADE_EN=1 behavioural + FADE_EN=0 bypass), one lib, two vsims.
# Gated on both files so projects without them are unaffected.
if ((Test-Path "$SRC/audio/sync_fade_gain.v") -and (Test-Path "tb_sync_fade_gain.v")) {
  Compile-Run -Lib work_sfs -Tag SFS -Files @("$SRC/audio/sync_fade_gain.v","tb_sync_fade_gain.v")
  Run-Tb -Lib work_sfs -Tb tb_sync_fade_gain -Tag SFS
  Add-Content $Log "########## RUN tag=SFS2 tb=tb_sync_fade_gain_byp lib=work_sfs"
  & vsim -c -lib work_sfs tb_sync_fade_gain_byp -do "run -all; quit -f" 2>&1 | Add-Content $Log
  Add-Content $Log ("########## EXIT tag=SFS2 code=" + $LASTEXITCODE)
}

# ---- 49-S1 media tone unit TB (NEW) ------------------------------------------
# Third source (lecture §2.7 pcm_media_tone counterpart).  Gated on the source
# file, so projects that do not carry it are unaffected (45/46/48 stay at 34 tags).
if ((Test-Path "$SRC/audio/pcm_media_tone.v") -and (Test-Path "tb_pcm_media_tone.v")) {
  Compile-Run -Lib work_mtn -Tag MTN -Files @("$SRC/audio/pcm_media_tone.v","tb_pcm_media_tone.v")
  Run-Tb -Lib work_mtn -Tb tb_pcm_media_tone -Tag MTN
}

# ---- 50-S1 switch blip unit TB (NEW) -----------------------------------------
# Lecture §2.7 blip-only counterpart (50 minimal rework).  Gated on the source
# file, so projects that do not carry it are unaffected (45/46/48 unaffected).
if ((Test-Path "$SRC/audio/pcm_switch_blip.v") -and (Test-Path "tb_pcm_switch_blip.v")) {
  Compile-Run -Lib work_blip -Tag BLIP -Files @("$SRC/audio/pcm_switch_blip.v","tb_pcm_switch_blip.v")
  Run-Tb -Lib work_blip -Tb tb_pcm_switch_blip -Tag BLIP
}

# ---- 49-S2 wav_pcm_source unit TB (NEW) --------------------------------------
# Lecture wav_stream_player source-side counterpart (threshold/hysteresis/pipeline
# migrated verbatim from pcm_contract_adapter).  Gated on the source file.
if ((Test-Path "$SRC/audio/wav_pcm_source.v") -and (Test-Path "tb_wav_pcm_source.v")) {
  Compile-Run -Lib work_wps2 -Tag WPS2 -Files @("$SRC/audio/wav_pcm_source.v","tb_wav_pcm_source.v")
  Run-Tb -Lib work_wps2 -Tb tb_wav_pcm_source -Tag WPS2
}
# ---- 49-S4 sync_fade_gain (NEW): behaviour + bypass in one file, two vsims ----
if ((Test-Path "$SRC/audio/sync_fade_gain.v") -and (Test-Path "tb_sync_fade_gain.v")) {
  Compile-Run -Lib work_fad -Tag FAD -Files @("$SRC/audio/sync_fade_gain.v","tb_sync_fade_gain.v")
  Run-Tb -Lib work_fad -Tb tb_sync_fade_gain -Tag FAD
  Run-Tb -Lib work_fad -Tb tb_sync_fade_gain_byp -Tag FAD2
}

# 19 (39 D14-S1) audio spectrum -- only in projects that carry the display layer
if (Test-Path "$SRC/display/audio_spectrum.v") {
  Compile-Run -Lib work_spc -Tag SPEC -Files @("$SRC/display/audio_band_energy.v","$SRC/display/audio_spectrum.v","tb_audio_band_energy.v","tb_audio_spectrum.v")
  Add-Content $Log "########## RUN tag=SPEC tb=tb_audio_band_energy lib=work_spc"
  & vsim -c -lib work_spc tb_audio_band_energy "-GSAMPLES=sine1k_samples.hex" "-GBANDS=sine1k_bands.hex" "-GPEAKS=sine1k_peaks.hex" -do "run -all; quit -f" 2>&1 | Add-Content $Log
  Add-Content $Log "########## EXIT tag=SPEC code=$LASTEXITCODE"
  Add-Content $Log "########## RUN tag=SPEC2 tb=tb_audio_spectrum lib=work_spc"
  & vsim -c -lib work_spc tb_audio_spectrum -GSPECTRUM_EN=1 -do "run -all; quit -f" 2>&1 | Add-Content $Log
  Add-Content $Log "########## EXIT tag=SPEC2 code=$LASTEXITCODE"
  # 40: the TB carries hierarchical debug probes (dut.g_full.*) that only exist
  # in the g_full branch, so the EN=0 run needs its own library compiled with
  # +define+SPECTRUM_FOLDED (vopt resolves hierarchical paths at load time).
  $spec3lib = "work_spc"
  if (Test-Path "$SRC/display/audio_wave_line.v") {
    if (Test-Path work_spcf) { & vdel -lib work_spcf -all 2>&1 | Out-Null }
    & vlib work_spcf 2>&1 | Add-Content $Log
    & vlog -work work_spcf +define+SPECTRUM_FOLDED "$SRC/display/audio_band_energy.v" "$SRC/display/audio_spectrum.v" tb_audio_band_energy.v tb_audio_spectrum.v 2>&1 | Add-Content $Log
    $spec3lib = "work_spcf"
  }
  Add-Content $Log "########## RUN tag=SPEC3 tb=tb_audio_spectrum lib=$spec3lib"
  & vsim -c -lib $spec3lib tb_audio_spectrum -GSPECTRUM_EN=0 -do "run -all; quit -f" 2>&1 | Add-Content $Log
  Add-Content $Log "########## EXIT tag=SPEC3 code=$LASTEXITCODE"
  # SPEC4 (39 D14-S1 P1): decay vector -- 8 loud windows + 56 silent ones, with
  # -GSILENT_TAIL=8 asserting that bars AND peak caps are flat on the baseline in
  # the tail ("play -> KEY4 stop -> fall back", the behaviour the idle-beat fix
  # enables).  Evidence trace is printed by the TB itself.
  $spec4extra = @()
  if (Test-Path "$SRC/display/audio_wave_line.v") { $spec4extra = @("-GNW=128") }
  Add-Content $Log "########## RUN tag=SPEC4 tb=tb_audio_band_energy (decay) lib=work_spc"
  & vsim -c -lib work_spc tb_audio_band_energy "-GSAMPLES=decay_samples.hex" "-GBANDS=decay_bands.hex" "-GPEAKS=decay_peaks.hex" "-GSILENT_TAIL=8" @spec4extra -do "run -all; quit -f" 2>&1 | Add-Content $Log
  Add-Content $Log "########## EXIT tag=SPEC4 code=$LASTEXITCODE"
  if (Test-Path "$SRC/display/audio_wave_line.v") {
    Compile-Run -Lib work_wav -Tag SPEC5 -Files @("+incdir+$SRC","$SRC/display/audio_wave_line.v","tb_audio_wave_line.v")
    Add-Content $Log "########## RUN tag=SPEC5 tb=tb_audio_wave_line lib=work_wav"
    & vsim -c -lib work_wav tb_audio_wave_line -GWAVE_EN=1 -do "run -all; quit -f" 2>&1 | Add-Content $Log
    Add-Content $Log "########## EXIT tag=SPEC5 code=$LASTEXITCODE"
    if (Test-Path work_wavf) { & vdel -lib work_wavf -all 2>&1 | Out-Null }
    & vlib work_wavf 2>&1 | Add-Content $Log
    & vlog -work work_wavf +define+WAVE_FOLDED +incdir+$SRC "$SRC/display/audio_wave_line.v" tb_audio_wave_line.v 2>&1 | Add-Content $Log
    Add-Content $Log "########## RUN tag=SPEC6 tb=tb_audio_wave_line(EN=0) lib=work_wavf"
    & vsim -c -lib work_wavf tb_audio_wave_line -GWAVE_EN=0 -do "run -all; quit -f" 2>&1 | Add-Content $Log
    Add-Content $Log "########## EXIT tag=SPEC6 code=$LASTEXITCODE"
  }
}

# ---- 41 project unit TBs (gated on files only 41+ carry) ----
# 41-S1 display-state tracker
if ((Test-Path "$SRC/display/disp_state_track.v") -and (Test-Path "tb_disp_state_track.v")) {
  Compile-Run -Lib work_dst -Tag DST -Files @("$SRC/display/disp_state_track.v","tb_disp_state_track.v")
  Run-Tb -Lib work_dst -Tb tb_disp_state_track -Tag DST
}
# 41-S3 period config
if ((Test-Path "$SRC/io/period_cfg.v") -and (Test-Path "tb_period_cfg.v")) {
  Compile-Run -Lib work_pc -Tag PCFG -Files @("$SRC/io/period_cfg.v","tb_period_cfg.v")
  Run-Tb -Lib work_pc -Tb tb_period_cfg -Tag PCFG
}
# 41-S4 audio volume (EN=1 behavioural + EN=0 passthrough in the same TB, no
# hierarchical probes, so one library serves both parameter runs)
if ((Test-Path "$SRC/audio/audio_volume.v") -and (Test-Path "tb_audio_volume.v")) {
  Compile-Run -Lib work_vol -Tag VOL -Files @("$SRC/audio/audio_volume.v","tb_audio_volume.v")
  Run-Tb -Lib work_vol -Tb tb_audio_volume -Tag VOL
  Add-Content $Log "########## RUN tag=VOL2 tb=tb_audio_volume(EN=0) lib=work_vol"
  & vsim -c -lib work_vol tb_audio_volume -GVOL_EN=0 -do "run -all; quit -f" 2>&1 | Add-Content $Log
  Add-Content $Log "########## EXIT tag=VOL2 code=$LASTEXITCODE"
}
# 41-S4 seven-segment three-page panel
if ((Test-Path "$SRC/io/seg7_panel.v") -and (Test-Path "tb_seg7_panel.v")) {
  Compile-Run -Lib work_sg7 -Tag SG7 -Files @("$SRC/io/seg7_panel.v","tb_seg7_panel.v")
  Run-Tb -Lib work_sg7 -Tb tb_seg7_panel -Tag SG7
}
# 41-S6 beeper
if ((Test-Path "$SRC/io/beeper.v") -and (Test-Path "tb_beeper.v")) {
  Compile-Run -Lib work_bee -Tag BEE -Files @("$SRC/io/beeper.v","tb_beeper.v")
  Run-Tb -Lib work_bee -Tb tb_beeper -Tag BEE
}

# ---- D02 S1 UART reporter (43-S1 NEW) --------------------------------------
# This group was MISSING from the suite until 43-S1.  Consequence found on 2026-09-12:
# tb_uart_status_reporter had been FAILING since 42-S3c (its banner expectation said
# bit=42000003 while its own DUT instantiation passed BIT_ID=32'h3600_0001) and nobody
# noticed, because "the TB exists" never meant "the TB runs".  Gated on both files, so
# projects that carry neither are unaffected.
if ((Test-Path "$SRC/io/uart_status_reporter.v") -and (Test-Path "tb_uart_status_reporter.v")) {
  Compile-Run -Lib work_urpt -Tag UART -Files @("$SRC/io/baud_tick.v","$SRC/io/uart_tx.v","$SRC/io/uart_status_reporter.v","tb_uart_status_reporter.v")
  Run-Tb -Lib work_urpt -Tb tb_uart_status_reporter -Tag UART
}

# ---- 44-S1a config layer: read-only SPI flash master (NEW) ------------------
# Gated on the source file, so projects that do not carry the config layer are
# unaffected.  This group exists from the day the module is introduced, because
# 43's lesson was exactly the opposite: a TB that is not named in the suite is a
# TB that never runs (tb_uart_status_reporter was failing silently for a month).
if ((Test-Path "$SRC/config/spi_flash_master.v") -and (Test-Path "tb_spi_flash_master.v")) {
  Compile-Run -Lib work_spif -Tag SPIF -Files @("$SRC/config/spi_flash_master.v","tb_spi_flash_master.v")
  Run-Tb -Lib work_spif -Tb tb_spi_flash_master -Tag SPIF
}

# ---- 44-S1b config layer: W25Q64 record store (NEW) -------------------------
# Gated on the source file so projects without the record layer are unaffected.
if ((Test-Path "$SRC/config/w25q64_record_store.v") -and (Test-Path "tb_w25q64_record_store.v")) {
  Compile-Run -Lib work_rst -Tag RST -Files @("$SRC/config/spi_flash_master.v","$SRC/config/w25q64_record_store.v","tb_w25q64_record_store.v")
  Run-Tb -Lib work_rst -Tb tb_w25q64_record_store -Tag RST
}

# ---- 44-S1c config layer: persistence policy (NEW) --------------------------
if ((Test-Path "$SRC/config/player_config_persistence.v") -and (Test-Path "tb_player_config_persistence.v")) {
  Compile-Run -Lib work_pers -Tag PERS -Files @("$SRC/config/player_config_persistence.v","tb_player_config_persistence.v")
  Run-Tb -Lib work_pers -Tb tb_player_config_persistence -Tag PERS
}


# ---- 51-S1 reset synchronizer unit TB (NEW) --------------------------------
# Lecture 6 (Flash boot / power-on self-start) section 2.1 counterpart: the
# async-assert / sync-release reset shaper that every clock domain in 51 uses.
# Gated on the source file, so projects that do not carry it (45/46/48/49/50)
# keep their existing tag count.
if ((Test-Path "$SRC/reset_sync.v") -and (Test-Path "tb_reset_sync.v")) {
  Compile-Run -Lib work_rstn -Tag RSTN -Files @("$SRC/reset_sync.v","tb_reset_sync.v")
  Run-Tb -Lib work_rstn -Tb tb_reset_sync -Tag RSTN
}
# ---- 53-S1 theme layer unit TB (NEW) ----------------------------------------
# Theme table: filter (attr[4]==1 / clus>=2 / name[0]!=0x2E) + dictionary-order
# insert + selector, fed by fss(SCAN_EN=1).  Three synthetic cards, three-way
# independent chain (DUT + TB-internal parser + Python oracle).  Gated on the
# source file so earlier projects are unaffected.
if ((Test-Path "$SRC/fs/theme_select.v") -and (Test-Path "tb_theme_select.v")) {
  Compile-Run -Lib work_tsel -Tag TSEL -Files @("$SRC/fs/fat32_volume_scanner.v","$SRC/fs/theme_select.v","tb_theme_select.v")
  foreach ($timg in @("theme_img.hex","theme_img_nodir.hex","theme_img_over.hex","theme_img_mixed.hex")) {
    Add-Content $Log ("########## RUN tag=TSEL_" + $timg + " tb=tb_theme_select img=" + $timg)
    & vsim -c -lib work_tsel tb_theme_select "-GIMG=$timg" -do "run -all; quit -f" 2>&1 | Add-Content $Log
    Add-Content $Log ("########## EXIT tag=TSEL_" + $timg + " code=" + $LASTEXITCODE)
  }
}
# ---- 58-S1 sector service unit TB (NEW) ------------------------------------
# Contract layer between the arbiter and sd_card_top (passthrough + byte_index/
# busy/synthesized-error observables for future readers).  Module lives in
# sd_read_arbiter.v (.al is at the 65-entry cap).  Gated on the TB file so older
# projects keep their tag count.
if ((Test-Path "$SRC/sd_card/sd_read_arbiter.v") -and (Test-Path "tb_sector_service.v")) {
  Compile-Run -Lib work_svc -Tag SVC -Files @("$SRC/sd_card/sd_read_arbiter.v","tb_sector_service.v")
  Run-Tb -Lib work_svc -Tb tb_sector_service -Tag SVC
}

# ---- 58-S3 fat32_file_streamer unit TB (NEW) -------------------------------
# Lecture-7 file-stream layer (7-state FSM, spc_shift write, file_abort port,
# error codes 0x21..0x26).  Mock sector server follows the 58-S1 service-layer
# contract (hold-style req, byte_index 0..511, level error).  Gated on the TB
# file so older projects keep their tag count.
if ((Test-Path "$SRC/fs/fat32_volume_scanner.v") -and (Test-Path "tb_file_streamer.v")) {
  Compile-Run -Lib work_fstr -Tag STR -Files @("$SRC/fs/fat32_volume_scanner.v","tb_file_streamer.v")
  Run-Tb -Lib work_fstr -Tb tb_file_streamer -Tag STR
}

# ---- 58-S4 wav_scan <-> streamer integration TB (NEW) ----------------------
# Head-scan handed to fat32_file_streamer: full minimal stack (wav_scan +
# wav_parse + streamer + sector service + mock SD with stall/late-end and
# driver-reinit cases).  Gated on the TB file so older projects are unaffected.
if ((Test-Path "$SRC/fs/fat32_volume_scanner.v") -and (Test-Path "tb_wav_scan_streamer.v")) {
  Compile-Run -Lib work_wss -Tag WSS -Files @("$SRC/fs/fat32_volume_scanner.v","$SRC/sd_card/sd_read_arbiter.v","$SRC/wav_scan.v","$SRC/wav_parse.v","tb_wav_scan_streamer.v")
  Run-Tb -Lib work_wss -Tb tb_wav_scan_streamer -Tag WSS
}

# ---- 59-S5 bmp_read<->streamer start-gate + owner arbitration TBs (NEW) ------
# S5SG: start-gate negative case (0-delay ack, abort-drain restart; holds until
# accepted).  S5OW: owner arbitration integration on the full sd_card_bmp stack
# (real card image; needs +acc for hierarchical probes -> own vsim invocation).
if ((Test-Path "$SRC/bmp_read.v") -and (Test-Path "tb_s5_startgate.v")) {
  Compile-Run -Lib work_s5sg -Tag S5SG -Files @("$SRC/image/bmp24_decoder.v","$SRC/bmp_read.v","$SRC/fs/fat32_volume_scanner.v","$SRC/sd_card/sd_read_arbiter.v","tb_s5_startgate.v")
  Run-Tb -Lib work_s5sg -Tb tb_s5_startgate -Tag S5SG
}
if ((Test-Path "$SRC/sd_card_bmp.v") -and (Test-Path "tb_s5_owner.v")) {
  Compile-Run -Lib work_s5ow -Tag S5OW -Files @("$SRC/sd_card_bmp.v","$SRC/image/bmp24_decoder.v","$SRC/bmp_read.v","$SRC/wav_scan.v","$SRC/wav_parse.v","$SRC/fs/fat32_volume_scanner.v","$SRC/sd_card/sd_read_arbiter.v","$SRC/nn_scale_write.v","$SRC/audio/wav_stream_player.v","$SRC/sd_card/sd_card_top.v","$SRC/sd_card/sd_card_cmd.v","$SRC/sd_card/sd_card_sec_read_write.v","$SRC/sd_card/spi_master.v","tb_s5_owner.v")
  Add-Content $Log "########## RUN tag=S5OW tb=tb_s5_owner lib=work_s5ow"
  $out = & vsim -c -voptargs=+acc -lib work_s5ow tb_s5_owner -do "run -all; quit -f" 2>&1
  $out | Add-Content $Log
  $fails = ($out | Select-String -Pattern "(^|#\s*)FAIL|TEST_FAIL|: [1-9][0-9]* ERRORS").Count
  Add-Content $Log ("########## EXIT tag=S5OW code=" + $LASTEXITCODE + " fails=" + $fails)
}
# ---- 59-S6 re-init regression TB (NEW) -------------------------------------
# S5RI: SD re-init (sd_init_done drop) must NOT push the ring back to image 0
# and must NOT auto-reload; re-scan must be idempotent (image_count not inflated).
if ((Test-Path "$SRC/bmp_read.v") -and (Test-Path "tb_s5_reinit.v")) {
  Compile-Run -Lib work_s5ri -Tag S5RI -Files @("$SRC/image/bmp24_decoder.v","$SRC/bmp_read.v","$SRC/fs/fat32_volume_scanner.v","tb_s5_reinit.v")
  Run-Tb -Lib work_s5ri -Tb tb_s5_reinit -Tag S5RI
}

# ---- 60-IR-S1 NEC IR decoder TB (NEW) --------------------------------------
# IRN: unit TB for ir_nec_dec (17-key table / inverse-check drop / repeat
# sequence / glitch silence / half-frame resync / +-25% boundary windows).
if ((Test-Path "$SRC/io/ir_nec_dec.v") -and (Test-Path "tb_ir_nec.v")) {
  Compile-Run -Lib work_irn -Tag IRN -Files @("$SRC/io/ir_nec_dec.v","tb_ir_nec.v")
  Run-Tb -Lib work_irn -Tb tb_ir_nec -Tag IRN
}

# ---- 62-A2: decoder unit TB group (restored 2026-09-20: the ps1 rebuild of
# 2026-09-11 dropped this group silently while the expand list kept the vectors;
# 62-A2 rewires E_DIM to header-mutual-validation so this coverage is mandatory.
# Vectors are per-project (62/sim = consistency-patched set; older trees keep
# their original two-class vectors with their own decoder RTL -> self-consistent).
if ((Test-Path "$SRC/image/bmp24_decoder.v") -and (Test-Path "tb_bmp24_decoder.v") -and (Test-Path "dec_ok_bytes.hex")) {
  Compile-Run -Lib work_dec -Tag DEC -Files @("$SRC/image/bmp24_decoder.v","tb_bmp24_decoder.v")
  Run-Tb -Lib work_dec -Tb tb_bmp24_decoder -Tag DEC
}

# ---- 62-A2: enumeration interval-boundary TB (new file exists only in 62/sim) ----
if ((Test-Path "$SRC/bmp_read.v") -and (Test-Path "tb_bmp_enum.v")) {
  Compile-Run -Lib work_en2 -Tag ENUM2 -Files @("$SRC/image/bmp24_decoder.v","$SRC/bmp_read.v","$SRC/fs/fat32_volume_scanner.v","$SRC/sd_card/sd_read_arbiter.v","tb_bmp_enum.v")
  Run-Tb -Lib work_en2 -Tb tb_bmp_enum -Tag ENUM2
}

# ---- 63-A1: frame_fifo_write stride-shelf unit TB (NEW) ---------------------
# REG2: row-stride + row-end burst clamp + short-burst finish (len % BURST_SIZE
# != 0 hang regression). Identity case T1 is the exact production config
# (active=800=FRAME_STRIDE, len=480000) and must stay beat-identical.
if ((Test-Path "$SRC/frame_fifo_write.v") -and (Test-Path "tb_reg2_stride.v")) {
  Compile-Run -Lib work_reg2 -Tag REG2 -Files @("$SRC/frame_fifo_write.v","tb_reg2_stride.v")
  Run-Tb -Lib work_reg2 -Tb tb_reg2_stride -Tag REG2
}

# ---- 63-A2: thumbnail-page full-chain TB (NEW; gated on the vector files) ---
# THM: mock SD(6 BMP mixed tiers) -> sd_card_bmp(jump+page FSM) -> real
# frame_read_write(stride cells) -> mock SDRAM; two pages vs Python oracle
# (bit-exact 480,000 words each + page_complete gating + empty-cell black).
if ((Test-Path "$SRC/sd_card_bmp.v") -and (Test-Path "tb_thumb_page.v") -and (Test-Path "fat32_img_thumb.hex")) {
  Compile-Run -Lib work_thm -Tag THM -Files @("$SRC/frame_fifo_write.v","$SRC/frame_fifo_read.v","$SRC/frame_read_write.v","../al_ip/afifo_16_32_256.v","../al_ip/afifo_32_16_256.v","$SRC/bmp_read.v","$SRC/image/bmp24_decoder.v","$SRC/fs/fat32_volume_scanner.v","$SRC/wav_scan.v","$SRC/wav_parse.v","$SRC/sd_card_bmp.v","$SRC/nn_scale_write.v","$SRC/audio/wav_stream_player.v","$SRC/ax_debounce.v","$SRC/sd_card/sd_read_arbiter.v","$SRC/sd_card/sd_card_top.v","$SRC/sd_card/sd_card_cmd.v","$SRC/sd_card/sd_card_sec_read_write.v","$SRC/sd_card/spi_master.v","tb_thumb_page.v")
  Add-Content $Log "########## RUN tag=THM tb=tb_thumb_page lib=work_thm"
  $out = & vsim -c -voptargs=+acc -lib work_thm tb_thumb_page -do "run -all; quit -f" 2>&1
  $out | Add-Content $Log
  $fails = ($out | Select-String -Pattern "(^|#\s*)FAIL|TEST_FAIL|: [1-9][0-9]* ERRORS").Count
  Add-Content $Log ("########## EXIT tag=THM code=" + $LASTEXITCODE + " fails=" + $fails)
}

# ---- 63-A3: thumbnail interaction control TB (NEW) -------------------------
# TCTL: media_player_control mode FSM -- carousel pause (PC), in-mode KEY2 =
# focus move not next (KR2), confirm gating by page_complete, exit reload,
# busy-ignore + audio auto-exit, plus the focus-frame hit equation (FB).
if ((Test-Path "$SRC/control/media_player_control.v") -and (Test-Path "tb_thumb_ctrl.v")) {
  Compile-Run -Lib work_tctl -Tag TCTL -Files @("$SRC/ax_debounce.v","$SRC/control/media_player_control.v","tb_thumb_ctrl.v")
  Run-Tb -Lib work_tctl -Tb tb_thumb_ctrl -Tag TCTL
}


# ---- 66-S1: lecture-style 4bank storage core unit TBs (NEW; gated on 66 files) ----
# MLD: loader unit TB (pixel count / burst order / short frame / decode / stall).
if ((Test-Path "$SRC/media/media_frame_loader.v") -and (Test-Path "tb_media_frame_loader.v")) {
  Compile-Run -Lib work_mld -Tag MLD -Files @("../al_ip/afifo_16_32_256.v","../al_ip/afifo_32_16_256.v","$SRC/media/media_frame_loader.v","tb_media_frame_loader.v")
  Run-Tb -Lib work_mld -Tb tb_media_frame_loader -Tag MLD
}

# MRD: reader unit TB (stream order/underflow/frame-overrun/burst-mutex).
if ((Test-Path "$SRC/media/media_frame_reader.v") -and (Test-Path "tb_media_frame_reader.v")) {
  Compile-Run -Lib work_mrd -Tag MRD -Files @("../al_ip/afifo_16_32_256.v","../al_ip/afifo_32_16_256.v","$SRC/media/fifo_prefetch_2.v","$SRC/media/media_frame_reader.v","tb_media_frame_reader.v")
  Run-Tb -Lib work_mrd -Tb tb_media_frame_reader -Tag MRD
}

# PGT: 68 bmp_read page-path TB (PAGE detect / page load keeps ring / goto / no-page ignore).
if ((Test-Path "tb_bmp_read_page.v") -and (Test-Path "$SRC/bmp_read.v")) {
  $pgtfiles = @("$SRC/image/bmp24_decoder.v","$SRC/bmp_read.v","tb_bmp_read_page.v")
  if (Test-Path "$SRC/fs/fat32_volume_scanner.v") { $pgtfiles += "$SRC/fs/fat32_volume_scanner.v" }
  Compile-Run -Lib work_pgt -Tag PGT -Files $pgtfiles
  Run-Tb -Lib work_pgt -Tb tb_bmp_read_page -Tag PGT
}
# NAV: 68 卡 thumb_nav 状态机 TB(进出页/焦点/选图/音频退页)。
if ((Test-Path "$SRC/control/thumb_nav.v") -and (Test-Path "tb_thumb_nav.v")) {
  Compile-Run -Lib work_nav -Tag NAV -Files @("$SRC/control/thumb_nav.v","tb_thumb_nav.v")
  Run-Tb -Lib work_nav -Tb tb_thumb_nav -Tag NAV
}
# OTHUMB: 68 卡焦点框 TB(直通/边框位置配色/四格基址)。
if ((Test-Path "$SRC/osd/osd_thumb.v") -and (Test-Path "tb_osd_thumb.v")) {
  Compile-Run -Lib work_ot -Tag OTHUMB -Files @("$SRC/osd/osd_thumb.v","tb_osd_thumb.v")
  Run-Tb -Lib work_ot -Tb tb_osd_thumb -Tag OTHUMB
}
# MBC: bank commit timing TB (swap -> next-frame-start commit, legacy clamp).
if ((Test-Path "$SRC/media/media_bank_commit.v") -and (Test-Path "tb_media_bank_commit.v")) {
  Compile-Run -Lib work_mbc -Tag MBC -Files @("$SRC/media/media_bank_commit.v","tb_media_bank_commit.v")
  Run-Tb -Lib work_mbc -Tb tb_media_bank_commit -Tag MBC
}

Add-Content $Log "########## BASELINE_DONE"
