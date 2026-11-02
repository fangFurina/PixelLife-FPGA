`timescale 1ns/1ps
module tb_rain_poetry;
reg clk=0;always #5 clk=~clk;
reg rst=0,stb=0,valid=0,active=0,poem=0,en=1,vs=0,hs=0,de=0;
reg [1:0] theme=1;
reg [10:0] x=0,y=0;
reg signed [15:0] l=0,r=0;
reg [23:0] rgb=24'h8090a0;
wire [23:0] out;wire ho,vo,deo;wire [10:0] xo,yo;
pcm_wave_vis #(.RAIN_STYLE(1)) dut(.clk_pixel(clk),.rst_n(rst),.samp_strobe(stb),
 .rain_active(active),.poetry_en(poem),.poem_sample_valid(valid),.samp_l(l),.samp_r(r),
 .theme_sel(theme),.en(en),.hs_in(hs),.vs_in(vs),.de_in(de),.hpos_in(x),.vpos_in(y),.rgb_in(rgb),
 .rgb_out(out),.hs_out(ho),.vs_out(vo),.de_out(deo),.hpos_out(xo),.vpos_out(yo));
integer errors=0,i,cue_n,cue_tick,previous_tick;
task check;input yes;input [255:0] msg;begin if(yes!==1)begin errors=errors+1;$display("FAIL %s",msg);end end endtask
task frame;begin @(negedge clk);vs=1;repeat(3)@(negedge clk);vs=0;repeat(3)@(negedge clk);end endtask
task samples;input integer n;begin @(negedge clk);valid=1;repeat(n)@(negedge clk);valid=0;end endtask
initial begin
 repeat(3)@(negedge clk);rst=1;active=1;
 samples(47999);check(dut.g_wave.poem_frame==29,"before cue frame");
 samples(1);poem=1;x=256;frame;
 check(dut.g_wave.cue_visible && dut.g_wave.cue_line==0,"first faint cue at 1s");
 check(dut.g_wave.text_alpha==1,"first fade step");
 samples(18*1600);frame;check(dut.g_wave.text_alpha==3,"full text opacity");
 // Zero-level valid samples advance; lack of valid samples freezes time.
 i=dut.g_wave.poem_frame;repeat(100)@(negedge clk);check(dut.g_wave.poem_frame==i,"underrun freezes sample clock");
 samples((124-48)*1600);frame;check(!dut.g_wave.cue_visible,"gap after first line");
 samples((154-124)*1600);frame;check(dut.g_wave.cue_line==1 && dut.g_wave.cue_visible,"second line cue");
 poem=0;frame;check(!dut.g_wave.shown_poetry,"hide text without restarting audio");
 poem=1;frame;check(dut.g_wave.cue_line==1,"reopen current cue");
 previous_tick=154;
 for(cue_n=2;cue_n<8;cue_n=cue_n+1) begin
   case(cue_n)
     2:cue_tick=274;3:cue_tick=402;4:cue_tick=528;
     5:cue_tick=648;6:cue_tick=774;default:cue_tick=874;
   endcase
   samples((cue_tick-previous_tick)*1600);frame;
   check(dut.g_wave.cue_visible && dut.g_wave.cue_line==cue_n,"each remaining poem cue");
   previous_tick=cue_tick;
 end
 // Exercise exact tail; no artificial auto replay after source EOF.
 samples(1575985-874*1600);frame;check(dut.g_wave.poem_frame==954,"scheduler stops after final cue");
 samples(1600);frame;check(dut.g_wave.poem_frame==954 && !dut.g_wave.cue_visible,"finished poem never repeats");
 active=0;repeat(3)@(negedge clk);check(dut.g_wave.poem_frame==0,"exit resets timeline");
 // Two-cycle passthrough outside rain and outside strip, all timing signals aligned.
 theme=0;poem=0;de=1;x=200;y=300;hs=1;rgb=24'h123456;
 repeat(3)@(negedge clk);check(out==rgb && xo==x && yo==y && ho==hs && deo==de,"other-theme pass-through");
 theme=1;active=1;y=570;frame;repeat(3)@(negedge clk);
 check(out==24'h091a2b,"rain dim strip per-channel");
 // Rain block peak must not cancel opposite-phase stereo channels.
 rst=0;repeat(3)@(negedge clk);rst=1;repeat(3)@(negedge clk);
 stb=1;l=16'sd8192;r=-16'sd8192;repeat(768)@(negedge clk);stb=0;frame;
 check(dut.g_wave.page_valid,"rain page completes in 48 blocks");
 check(dut.g_wave.pmem[{dut.g_wave.disp,9'd0}]==8'd32,"opposite stereo peak survives");
 x=21;y=555;de=1;repeat(3)@(negedge clk);check(out==24'h90bcae,"block bar reaches peak height");
 x=0;y=599;repeat(3)@(negedge clk);check(out==24'h091a2b,"black band covers last active row");
 if(errors==0)$display("RAIN_POETRY_PASS");else $fatal(1,"RAIN_POETRY_FAIL errors=%0d",errors);
 $finish;
end
initial begin #30000000;$fatal(1,"timeout");end
endmodule
