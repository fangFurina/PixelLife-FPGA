`timescale 1ns/1ps
module tb_rain_poetry_loop;
reg clk=0;always #5 clk=~clk;
reg rst=0,active=0,valid=0,vs=0;
wire [23:0] rgb;
pcm_wave_vis #(.RAIN_STYLE(1),.RAIN_LOOP(1)) dut(.clk_pixel(clk),.rst_n(rst),
 .samp_strobe(1'b0),.samp_l(16'sd0),.samp_r(16'sd0),.rain_active(active),.poetry_en(active),.poem_sample_valid(valid),
 .theme_sel(2'd1),.en(1'b1),.hs_in(1'b0),.vs_in(vs),.de_in(1'b0),.hpos_in(11'd0),.vpos_in(11'd0),.rgb_in(24'd0),
 .rgb_out(rgb),.hs_out(),.vs_out(),.de_out(),.hpos_out(),.vpos_out());
integer errors=0;
task frame;begin @(negedge clk);vs=1;repeat(3)@(negedge clk);vs=0;repeat(3)@(negedge clk);end endtask
task samples;input integer n;begin @(negedge clk);valid=1;repeat(n)@(negedge clk);valid=0;end endtask
initial begin
 repeat(12)@(negedge clk);rst=1;active=1;
 samples(48000);frame;if(!dut.g_wave.cue_visible || dut.g_wave.cue_line!=0)errors=errors+1;
 samples(1575984-48000);if(dut.g_wave.poem_frame!=984 || dut.g_wave.pcm_phase!=1584)errors=errors+1;
 samples(1);frame;if(dut.g_wave.poem_frame!=0 || dut.g_wave.clock_line!=0 || dut.g_wave.cue_visible)errors=errors+1;
 samples(48000);frame;if(!dut.g_wave.cue_visible || dut.g_wave.cue_line!=0)errors=errors+1;
 samples(1575985-48000);frame;if(dut.g_wave.poem_frame!=0 || dut.g_wave.clock_line!=0)errors=errors+1;
 active=0;repeat(3)@(negedge clk);if(dut.g_wave.poem_frame!=0)errors=errors+1;
 if(errors==0)$display("RAIN_POETRY_LOOP_PASS two_periods");else $fatal(1,"RAIN_POETRY_LOOP_FAIL %0d",errors);$finish;
end
initial begin #40000000;$fatal(1,"poetry loop timeout");end
endmodule
