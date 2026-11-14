`timescale 1ns/1ps
// Diagnostic renderer capture: chosen cue time is forced only in this TB.
module tb_rain_capture;
reg clk=0;always #5 clk=~clk;
reg rst=0,vs=0,de=0,stb=0;reg [10:0] x=0,y=0;
reg [23:0] rgb=0;reg signed [15:0] l=0,r=0;
wire [23:0] out;wire deo;wire [10:0] xo,yo;
reg [23:0] bg[0:479999];reg [31:0] audio[0:1199];
pcm_wave_vis #(.RAIN_STYLE(1)) dut(.clk_pixel(clk),.rst_n(rst),.samp_strobe(stb),
 .rain_active(1'b1),.poetry_en(1'b1),.poem_sample_valid(1'b0),.samp_l(l),.samp_r(r),
 .theme_sel(2'd1),.en(1'b1),.hs_in(1'b0),.vs_in(vs),.de_in(de),.hpos_in(x),.vpos_in(y),.rgb_in(rgb),
 .rgb_out(out),.hs_out(),.vs_out(),.de_out(deo),.hpos_out(xo),.vpos_out(yo));
integer i,j,f,n=0,maxheight=0,barpixels=0;
reg capture=0;
always @(negedge clk) if(capture && deo)begin
 if(dut.g_wave.rain_height>maxheight)maxheight=dut.g_wave.rain_height;
 if(dut.g_wave.draw)barpixels=barpixels+1;
 $fwrite(f,"%c%c%c",out[23:16],out[15:8],out[7:0]);n=n+1;
end
initial begin
 $readmemh("capture_bg.hex",bg);$readmemh("capture_audio.hex",audio);
 repeat(4)@(negedge clk);rst=1;
 for(i=0;i<1200;i=i+1)begin @(negedge clk);stb=1;l=audio[i][15:0];r=audio[i][31:16];end
 @(negedge clk);stb=0;vs=1;repeat(4)@(negedge clk);vs=0;repeat(4)@(negedge clk);
 force dut.g_wave.shown_frame=10'd60;
 force dut.g_wave.shown_poetry=1'b1;
 force dut.g_wave.band_fade=4'd8;
 f=$fopen("rain_actual_renderer.ppm","wb");$fwrite(f,"P6\n800 600\n255\n");capture=1;
 for(j=0;j<600;j=j+1)for(i=0;i<800;i=i+1)begin
  @(negedge clk);de=1;x=i;y=j;rgb=bg[j*800+i];
 end
 @(negedge clk);de=0;repeat(4)@(negedge clk);capture=0;$fclose(f);
 if(n!=480000)$fatal(1,"capture count %0d",n);
 $display("RAIN_CAPTURE_PASS pixels=%0d maxheight=%0d barpixels=%0d",n,maxheight,barpixels);$finish;
end
endmodule
