`timescale 1ns/1ps
module tb_theme_soft_bridge;
 reg clk=0,wr=0,rst=0,scene=0,cancel=0,frame=0,bypass=0;
 always #12.5 clk=~clk;always #10 wr=~wr;
 reg [3:0] divider=0;wire tick=divider==0;
 always @(posedge clk)divider<=divider+1'b1;
 integer fc=0;
 always @(posedge clk)if(tick)begin if(fc==799)begin fc<=0;frame<=~frame;end else fc<=fc+1;end
 wire held,afull,stb;wire signed [15:0] l,r;wire active;
 reg signed [15:0] last_l=0,last_r=0;
 always @(negedge clk)if(stb)begin last_l=l;last_r=r;end
 theme_audio_tail tail(.clk(wr),.rst_n(rst),.scene(scene),.frame_tg(frame),.cancel(cancel),.scene_hold(held));
 reg push=0;
 always @(negedge wr)push<=rst && held && !afull;
 hdmi_audio_bridge #(.THEME_SOFT(1),.BOOT_EN(1),.THEME_EN(1),.FADE_EN(1),.GAIN_DSP(1),.VOLUME_EN(1),.VOLUME_75(1),.BLIP_EN(1),.FOCUS_UI_EN(1)) dut(
 .soft_run(scene),.soft_bypass(bypass),.boot_active(1'b0),.boot_pcm(32'd0),.boot_tick(),
 .volume_shift(2'd1),.volume_mute(1'b0),.volume_changed(1'b0),.volume_safe(),
 .clk_pixel(clk),.rst_pix_n(rst),.wr_clk(wr),.rst_n(rst),
 .mode_audio(1'b0),.play_toggle(1'b0),.theme_play(held),.tone_en_3s(1'b0),
 .ui_sel_tg(1'b0),.ui_ok_tg(1'b0),.focus_ui(1'b0),.focus_flush(1'b0),.focus_sel_tg(1'b0),.focus_ok_tg(1'b0),
 .wav_wr_data({16'hC000,16'h4000}),.wav_wr_en(push),.wav_afull(afull),
 .enc_strobe(stb),.enc_l(l),.enc_r(r),.obs_wav_active(active),.obs_started(),.obs_underrun(),
 .aud_boost(),.tap_stb(),.tap_l(),.tap_r(),.tap_idle(),.poem_sample_valid(),.poem_playing(),.mode_audio_v());
 task samples;input integer n;integer k;begin for(k=0;k<n;k=k+1)begin @(posedge clk);while(!tick)@(posedge clk);end @(negedge clk);end endtask
 integer previous,nowamp,k,heard;
 initial begin
  force dut.tone_strobe=tick;
  #1;rst=0;#100;rst=1;scene=1;
  wait(active);samples(2);if(last_l>256 || last_l<0)$fatal(1,"first sample not soft %0d",last_l);
  samples(4200);if(last_l!==16'sd8192 || last_r!==-16'sd8192)$fatal(1,"full gain %0d/%0d",last_l,last_r);
  scene=0;previous=8192;heard=0;
  for(k=0;k<128;k=k+1)begin
   samples(32);nowamp=last_l;if(nowamp<0 || nowamp>previous)$fatal(1,"not monotonic fade down");
   if(nowamp>0)heard=heard+1;previous=nowamp;
  end
  samples(10);if(last_l!==0 || heard<100)$fatal(1,"tail was cut instead of faded");
  wait(!held);samples(20);
  scene=1;wait(active);samples(600);scene=0;samples(100);scene=1;samples(4200);
  if(last_l!==16'sd8192)$fatal(1,"rapid restart failed");
  // Menu/ownership cancellation must not leave a background player running.
  scene=0;cancel=1;samples(5);if(held || active)$fatal(1,"cancel did not release player");
  cancel=0;scene=1;wait(active);bypass=1;samples(300);
  if(last_l!==16'sd8192)$fatal(1,"reminder bypass was attenuated");
  $display("THEME_SOFT_BRIDGE PASS first sample, real FIFO tail, quick restart, cancel, reminder bypass");$finish;
 end
 initial begin #100000000;$fatal(1,"bridge timeout");end
endmodule
