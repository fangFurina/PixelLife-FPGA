`timescale 1ns/1ps
module tb_focus_sfx;
reg clk=0;always #5 clk=~clk;
reg rst=0,rs=0,ro=0,fs=0,fo=0;wire aa,ba;wire signed [15:0] al,ar,bl,br;
integer n,checks=0;reg checking=0;
pcm_ui_synth #(.FOCUS_EN(1)) a(.clk_pixel(clk),.rst_n(rst),.a48_strobe(1'b1),.ev_sel_tg(1'b0),.ev_ok_tg(1'b0),.focus_sel_tg(fs),.focus_ok_tg(fo),.cancel(1'b0),.act(aa),.sample_l(al),.sample_r(ar));
pcm_ui_synth_ref b(.clk_pixel(clk),.rst_n(rst),.a48_strobe(1'b1),.ev_sel_tg(rs),.ev_ok_tg(ro),.cancel(1'b0),.act(ba),.sample_l(bl),.sample_r(br));
always @(posedge clk)begin #1;if(checking)begin checks=checks+1;if({aa,al,ar}!={ba,bl,br})$fatal(1,"focus SFX differs from frozen menu audio");end end
initial begin repeat(3)@(negedge clk);rst=1;
@(negedge clk);rs=1;repeat(2)@(negedge clk);fs=1;checking=1;
repeat(3000)@(negedge clk);checking=0;
ro=1;repeat(2)@(negedge clk);fo=1;checking=1;repeat(5800)@(negedge clk);
$display("FOCUS_SFX BIT_EQUAL PASS checks=%0d",checks);$finish;end
endmodule
