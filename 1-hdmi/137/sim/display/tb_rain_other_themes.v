`timescale 1ns/1ps
module tb_rain_other_themes;
reg clk=0;always #5 clk=~clk;
reg rst=0,stb=0,vs=0,de=0,hs=0,en=1;
reg [1:0] theme=0;
reg [10:0] x=0,y=0;
reg signed [15:0] l=0,r=0;
reg [23:0] rgb=0;
wire [23:0] a,b;
wire ha,hb,va,vb,da,db;wire [10:0] xa,xb,ya,yb;
pcm_wave_vis #(.RAIN_STYLE(1)) new_dut(.clk_pixel(clk),.rst_n(rst),.samp_strobe(stb),
 .rain_active(1'b0),.poetry_en(1'b0),.poem_sample_valid(1'b0),
 .samp_l(l),.samp_r(r),.theme_sel(theme),.en(en),.hs_in(hs),.vs_in(vs),.de_in(de),
 .hpos_in(x),.vpos_in(y),.rgb_in(rgb),.rgb_out(a),.hs_out(ha),.vs_out(va),.de_out(da),.hpos_out(xa),.vpos_out(ya));
pcm_wave_vis_parent old_dut(.clk_pixel(clk),.rst_n(rst),.samp_strobe(stb),
 .samp_l(l),.samp_r(r),.theme_sel(theme),.en(en),.hs_in(hs),.vs_in(vs),.de_in(de),
 .hpos_in(x),.vpos_in(y),.rgb_in(rgb),.rgb_out(b),.hs_out(hb),.vs_out(vb),.de_out(db),.hpos_out(xb),.vpos_out(yb));
integer i,errors=0,drawn=0;
always @(negedge clk) if(rst) begin
 if({a,ha,va,da,xa,ya}!=={b,hb,vb,db,xb,yb}) begin errors=errors+1;if(errors<5)$display("FAIL cycle=%0d",i);end
 if(old_dut.g_wave.draw)drawn=drawn+1;
end
initial begin
 repeat(4)@(negedge clk);rst=1;
 for(i=0;i<180000;i=i+1)begin
  @(negedge clk);stb=(i%7==0);l=$random;r=$random;rgb=$random;
  x=i%800;y=520+(i/800)%29;de=1;hs=i%997<3;vs=i%8000<5;
  theme=(i<90000)?0:2;en=(i%30000<25000);
 end
 @(negedge clk);rst=0;repeat(3)@(negedge clk);
 if(errors==0 && drawn>0)$display("OTHER_THEMES_EQ_PASS drawn=%0d",drawn);
 else $fatal(1,"OTHER_THEMES_EQ_FAIL errors=%0d drawn=%0d",errors,drawn);
 $finish;
end
endmodule
