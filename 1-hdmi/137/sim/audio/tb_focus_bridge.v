`timescale 1ns/1ps
module tb_focus_bridge #(parameter FADE_MODE=0);
reg pclk=0,wclk=0;always #12.5 pclk=~pclk;always #10 wclk=~wclk;
reg rst=0,play=0,flush=0,ui=0,sel=0,ok=0,wr=0;reg [31:0] data=32'h22221111;
wire afull,strobe;wire signed [15:0] l,r;wire active;
hdmi_audio_bridge #(.BLIP_EN(1),.FOCUS_UI_EN(1),.FADE_EN(FADE_MODE),.THEME_EN(1)) d(
.clk_pixel(pclk),.rst_pix_n(rst),.wr_clk(wclk),.rst_n(rst),.mode_audio(1'b0),.play_toggle(1'b0),.theme_play(play),.tone_en_3s(1'b0),
.ui_sel_tg(1'b0),.ui_ok_tg(1'b0),.focus_sel_tg(sel),.focus_ok_tg(ok),.focus_ui(ui),.focus_flush(flush),
.wav_wr_data(data),.wav_wr_en(wr),.wav_afull(afull),.enc_strobe(strobe),.enc_l(l),.enc_r(r),.aud_boost(),.poem_sample_valid(),.poem_playing(),
.tap_stb(),.tap_l(),.tap_r(),.tap_idle(),.mode_audio_v(),.obs_wav_active(active),.obs_started(),.obs_underrun());
integer n,count=0,k;reg checking=0,matched;
reg tap_check;reg signed [15:0] tap_left_check,tap_right_check;
always @(posedge pclk)if(rst)begin
 tap_check=d.tap_stb_raw;tap_left_check=d.tap_l_raw;tap_right_check=d.tap_r_raw;
 #1;if({d.tap_stb,d.tap_l,d.tap_r}!={tap_check,tap_left_check,tap_right_check})$fatal(1,"analysis pipeline alignment");
end
always @(posedge pclk)if(checking && strobe && active)begin
 matched=0;
 if(FADE_MODE && l==0 && r==0)matched=1;
 for(k=0;k<5;k=k+1)if(l==(16'h3333>>k) && r==(16'h4444>>k) && (FADE_MODE || k==0))matched=1;
 if(!matched)$fatal(1,"old samples leaked across flush");
 count=count+1;
end
task fill;input [31:0] pattern;begin
data=pattern;for(n=0;n<500;n=n+1)begin @(negedge wclk);if(afull)$fatal(1,"unexpected full");wr=1;end
@(negedge wclk);wr=0;repeat(10)@(negedge wclk);end endtask
initial begin
repeat(5)@(negedge wclk);rst=1;fill(32'h22221111);
if(d.fifo_used<480)$fatal(1,"fill not visible");flush=1;repeat(20)@(negedge wclk);
if(d.fifo_used!=0)$fatal(1,"flush failed");flush=0;repeat(20)@(negedge wclk);
fill(32'h44443333);play=1;checking=1;
wait(count>=(FADE_MODE ? 300:20));checking=0;ui=1;@(negedge pclk);sel=1;repeat(5)@(negedge pclk);
if(!d.ui_act_w)$fatal(1,"selection silent while WAV active");
@(negedge pclk);ok=1;repeat(5)@(negedge pclk);if(!d.ui_act_w)$fatal(1,"confirmation silent");
ui=0;repeat(5)@(negedge pclk);if(d.ui_act_w)$fatal(1,"music handoff did not cancel UI");
play=0;flush=1;repeat(20)@(negedge pclk);if(d.fifo_used!=0)$fatal(1,"restore flush");
$display("FOCUS_BRIDGE FLUSH/SFX ALL PASS samples=%0d",count);$finish;
end
initial begin #30000000;$fatal(1,"timeout");end
endmodule
