`timescale 1ns/1ps
module tb_subtitle_no_gap;
 reg clk=0,rst_n=0,vs=0;always #12.5 clk=~clk;
 wire [23:0] rgb0,rgb1;
 osd_subtitle #(.ENVIRONMENT(0)) legacy(.clk_pixel(clk),.rst_n(rst_n),.environment(34'd0),.en(1'b1),
 .hs_in(1'b0),.vs_in(vs),.de_in(1'b0),.hpos_in(11'd0),.vpos_in(11'd0),.rgb_in(24'd0),.rgb_out(rgb0));
 osd_subtitle #(.ENVIRONMENT(1)) env(.clk_pixel(clk),.rst_n(rst_n),.environment({1'b1,1'b0,16'h0253,16'h0568}),.en(1'b1),
 .hs_in(1'b0),.vs_in(vs),.de_in(1'b0),.hpos_in(11'd0),.vpos_in(11'd0),.rgb_in(24'd0),.rgb_out(rgb1));
 integer k,expected0=0,expected1=0,wrap0=0,wrap1=0,old0,old1;
 task frame;begin
  @(negedge clk);vs=1;repeat(4)@(negedge clk);vs=0;repeat(4)@(negedge clk);
 end endtask
 initial begin repeat(4)@(negedge clk);rst_n=1;
  for(k=0;k<4100;k=k+1)begin
   old0=expected0;old1=expected1;
   expected0=(expected0+1)%(800+15*16);
   expected1=(expected1+1)%(800+34*16);
   frame;
   if(legacy.offset!==expected0 || env.offset!==expected1)$fatal(1,"scroll position k=%0d offsets=%0d/%0d",k,legacy.offset,env.offset);
   if(expected0==0)begin
    if(800+15*16-old0!=1)$fatal(1,"legacy restarted before/after tail exit");wrap0=wrap0+1;
   end
   if(expected1==0)begin
    if(800+34*16-old1!=1)$fatal(1,"environment restarted before/after tail exit");wrap1=wrap1+1;
   end
  end
  if(wrap0<3 || wrap1<3)$fatal(1,"not enough wrap coverage");
  @(negedge clk);rst_n=0;repeat(4)@(negedge clk);
  if(legacy.offset!=0 || env.offset!=0)$fatal(1,"reset not at start");
  rst_n=1;frame;if(legacy.offset!=1 || env.offset!=1)$fatal(1,"reset resume cadence");
  $display("SUBTITLE_NO_GAP_PASS frames=4100 legacy_wraps=%0d env_wraps=%0d tail_exit_then_right_restart reset speed_unchanged",wrap0,wrap1);$finish;
 end
endmodule
