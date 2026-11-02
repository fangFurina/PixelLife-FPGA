`timescale 1ns/1ps
// Real WAV stimulus, natural PCM timeline; no force statements.
module tb_rain_entrance_capture;
reg clk=0;always #5 clk=~clk;
reg rst=0,vs=0,de=0,stb=0,valid=0;reg [10:0] x=0,y=0;
reg [23:0] rgb=0;reg signed [15:0] l=0,r=0;
wire [23:0] out;wire deo;wire [10:0] xo,yo;
reg [23:0] bg[0:479999];reg [31:0] audio[0:287999];
pcm_wave_vis #(.RAIN_STYLE(1)) dut(.clk_pixel(clk),.rst_n(rst),.samp_strobe(stb),
 .rain_active(1'b1),.poetry_en(1'b1),.poem_sample_valid(valid),.samp_l(l),.samp_r(r),
 .theme_sel(2'd1),.en(1'b1),.hs_in(1'b0),.vs_in(vs),.de_in(de),.hpos_in(x),.vpos_in(y),.rgb_in(rgb),
 .rgb_out(out),.hs_out(),.vs_out(),.de_out(deo),.hpos_out(xo),.vpos_out(yo));
integer i,j,f,n=0,step,index=0,total=0;
reg capture=0;reg [511:0] name;
always @(negedge clk) if(capture && deo)begin
 $fwrite(f,"%c%c%c",out[23:16],out[15:8],out[7:0]);n=n+1;
end
initial begin
 $readmemh("capture_bg.hex",bg);$readmemh("dynamic_audio.hex",audio);
 repeat(12)@(negedge clk);rst=1;
 for(step=0;step<=135;step=step+1)begin
  if(step!=0)for(i=0;i<1600;i=i+1)begin
   @(negedge clk);stb=1;valid=1;l=audio[index][15:0];r=audio[index][31:16];
   vs=(index%800<4);index=index+1;
  end
  @(negedge clk);stb=0;valid=0;vs=1;repeat(4)@(negedge clk);vs=0;repeat(4)@(negedge clk);
  $sformat(name,"entrance_%03d.ppm",step);f=$fopen(name,"wb");$fwrite(f,"P6\n800 140\n255\n");capture=1;n=0;
  for(j=460;j<600;j=j+1)for(i=0;i<800;i=i+1)begin @(negedge clk);de=1;x=i;y=j;rgb=bg[j*800+i];end
  @(negedge clk);de=0;repeat(4)@(negedge clk);capture=0;$fclose(f);
  if(n!=112000)$fatal(1,"pixel count");
  $display("CAPTURE t=%0dms cue=%0d visible=%0d pcm=%0d",step*1000/30,dut.g_wave.cue_line,dut.g_wave.cue_visible,index);
 end
 $display("RAIN_ENTRANCE_CAPTURE_PASS");$finish;
end
endmodule
