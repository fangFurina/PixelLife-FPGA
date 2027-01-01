`timescale 1ns/1ps
module tb_rain_only_binding;
reg clk=0;always #5 clk=~clk;reg rst=0,act=0,en=0,stb=0,vs=0;reg [1:0] theme=0;reg [10:0] x=0,y=0;reg signed [15:0] l=0,rr=0;reg [23:0] rgb=0;
wire [23:0] ar,br;wire [10:0] ax,ay,bx,by;wire ad,bd,ah,bh,av,bv;reg [23:0] q0=0,q1=0;reg [2:0] act_history=0;integer i,checks=0,rainchanges=0;
pcm_wave_vis #(.RAIN_STYLE(1),.RAIN_LOOP(1)) reference(.clk_pixel(clk),.rst_n(rst),.samp_strobe(stb),.rain_active(act),.poetry_en(act),.poem_sample_valid(stb && act),.samp_l(l),.samp_r(rr),.theme_sel(theme),.en(en),.hs_in(1'b0),.vs_in(vs),.de_in(1'b1),.hpos_in(x),.vpos_in(y),.rgb_in(rgb),.rgb_out(ar),.hpos_out(ax),.vpos_out(ay),.de_out(ad),.hs_out(ah),.vs_out(av));
pcm_wave_vis #(.RAIN_STYLE(1),.RAIN_LOOP(1)) candidate(.clk_pixel(clk),.rst_n(rst),.samp_strobe(stb),.rain_active(act),.poetry_en(act),.poem_sample_valid(stb && act),.samp_l(l),.samp_r(rr),.theme_sel(2'd1),.en(en),.hs_in(1'b0),.vs_in(vs),.de_in(1'b1),.hpos_in(x),.vpos_in(y),.rgb_in(rgb),.rgb_out(br),.hpos_out(bx),.vpos_out(by),.de_out(bd),.hs_out(bh),.vs_out(bv));
always @(posedge clk)begin q0<=rgb;q1<=q0;act_history<={act_history[1:0],act};end
initial begin repeat(5)@(negedge clk);rst=1;
for(i=0;i<130000;i=i+1)begin @(negedge clk);
 if(i>3)begin checks=checks+1;if({ax,ay,ad,ah,av}!={bx,by,bd,bh,bv} || ar!==br)$fatal(1,"rain/bypass mismatch cycle%0d",i);
 if(!act && act_history==0 && br!==q1)$fatal(1,"non-rain must bypass");if(act && br!=q1)rainchanges=rainchanges+1;end
 theme=(i<5000)?0:(i<120000)?1:2;act=(i>=6000 && i<119000);en=act;
 stb=i%2==0;l=16'sd24000;rr=16'sd15000;vs=i%2400>=2397;x=i%800;y=460+(i/800)%140;rgb={x[7:0],y[7:0],8'h70};
end
if(rainchanges==0)$fatal(1,"no bars/poetry exercised");$display("RAIN_ONLY_BINDING_PASS cycles=%0d rain_pixels=%0d inactive_bypass=1",checks,rainchanges);$finish;end
endmodule
