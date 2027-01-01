`timescale 1ns/1ps
module tb_test_card_audio_130;
 reg clk=0,wrclk=0,rst=0,tone=0,boot=0,theme=0;
 always #12.5 clk=~clk;always #10 wrclk=~wrclk;
 wire active,stb0,stb1,boost0,boost1;wire signed [15:0] l0,l1,r0,r1;
 integer errors=0,checks=0,active_cycles=0;
 hdmi_audio_bridge #(.THEME_SOFT(1),.BOOT_EN(1),.GAIN_DSP(1),.VOLUME_75(1),
 .VOLUME_EN(1),.BLIP_EN(1),.FOCUS_UI_EN(1),.FADE_EN(1),.TONE_PRIORITY(1),.THEME_EN(1)) dut(
 .clk_pixel(clk),.wr_clk(wrclk),.rst_pix_n(rst),.rst_n(rst),
 .soft_run(1'b0),.soft_bypass(1'b0),.boot_active(boot),.boot_pcm(32'h10203040),
 .volume_shift(2'b0),.volume_mute(1'b0),.volume_changed(1'b0),
 .mode_audio(1'b0),.play_toggle(1'b0),.theme_play(theme),.tone_en_3s(tone),
 .ui_sel_tg(1'b0),.ui_ok_tg(1'b0),.focus_ui(1'b0),.focus_flush(1'b0),
 .focus_sel_tg(1'b0),.focus_ok_tg(1'b0),.wav_wr_en(1'b0),.wav_wr_data(32'b0),
 .test_tone_active(active),.enc_strobe(stb0),.enc_l(l0),.enc_r(r0),.aud_boost(boost0));
 hdmi_audio_bridge_reference #(.THEME_SOFT(1),.BOOT_EN(1),.GAIN_DSP(1),.VOLUME_75(1),
 .VOLUME_EN(1),.BLIP_EN(1),.FOCUS_UI_EN(1),.FADE_EN(1),.TONE_PRIORITY(1),.THEME_EN(1)) refdut(
 .clk_pixel(clk),.wr_clk(wrclk),.rst_pix_n(rst),.rst_n(rst),
 .soft_run(1'b0),.soft_bypass(1'b0),.boot_active(boot),.boot_pcm(32'h10203040),
 .volume_shift(2'b0),.volume_mute(1'b0),.volume_changed(1'b0),
 .mode_audio(1'b0),.play_toggle(1'b0),.theme_play(theme),.tone_en_3s(tone),
 .ui_sel_tg(1'b0),.ui_ok_tg(1'b0),.focus_ui(1'b0),.focus_flush(1'b0),
 .focus_sel_tg(1'b0),.focus_ok_tg(1'b0),.wav_wr_en(1'b0),.wav_wr_data(32'b0),
 .enc_strobe(stb1),.enc_l(l1),.enc_r(r1),.aud_boost(boost1));
 always @(posedge clk)begin
   #1;
   if(rst)begin
     checks=checks+1;
     if({stb0,l0,r0,boost0}!=={stb1,l1,r1,boost1})begin
       if(errors<5)$display("FAIL audio differs from frozen source");errors=errors+1;
     end
     if(active!==(dut.au_sync2 && !boot))begin
       if(errors<5)$display("FAIL test card source ownership");errors=errors+1;
     end
     if(active)active_cycles=active_cycles+1;
   end
 end
 initial begin
   repeat(8)@(negedge clk);rst=1;
   repeat(1000)@(negedge clk);tone=1;
   repeat(10000)@(negedge clk);tone=0;
   repeat(1000)@(negedge clk);theme=1;tone=1;
   repeat(10000)@(negedge clk);boot=1;
   repeat(2000)@(negedge clk);boot=0;
   repeat(1000)@(negedge clk);tone=0;theme=0;
   repeat(1000)@(negedge clk);tone=1;
   repeat(1000)@(negedge clk);rst=0;
   repeat(4)@(negedge clk);tone=0;rst=1;
   repeat(100)@(negedge clk);
   if(active_cycles==0)errors=errors+1;
   if(errors)$display("TEST_CARD_AUDIO_130 FAILED errors=%0d",errors);
   else $display("TEST_CARD_AUDIO_130 ALL PASS old_new_audio_cycles=%0d active_cycles=%0d",checks,active_cycles);
   $finish;
 end
endmodule
