`timescale 1ns/1ps
module tb_v17_media;
reg mc=0,pc=0;always #4 mc=~mc;always #12.5 pc=~pc;
reg rst=1;wire hs,vs,de;wire [10:0] x,y;
color_bar timing(pc,rst,hs,vs,de,,x,y,,,);
reg [31:0] memory[0:545791];reg [23:0] golden[0:479999];
wire req,aa,done,fault;wire [20:0] addr;wire [31:0] pcm;wire [23:0] rgb;
reg ack=0,finish=0,valid=0;reg [31:0] data=0;
reg [1:0] ms=0;integer n=0,delay=0;reg [20:0] base;
integer ticks=0,sample=0,checked=0,framechecks=0;
reg tick=0;integer divider=0;
boot_media dut(.mem_clk(mc),.mem_rst(rst),.pix_clk(pc),.pix_rst(rst),
 .resident(!rst),.failed(1'b0),.main_ready(1'b1),.vs_frame(vs),.de(de),.hpos(x),.vpos(y),.main_rgb(24'h123456),
 .shared_req(req),.shared_addr(addr),.shared_ack(ack),.shared_finish(finish),.rd_valid(valid),.rd_data(data),
 .sample_tick(tick),.audio_active(aa),.audio_pcm(pcm),.intro_done(done),.rgb_out(rgb),.fault(fault));
// Registered SDRAM return with a variable25..56-cycle service delay.
always @(negedge mc)begin
 ack=0;finish=0;valid=0;
 if(rst)begin ms=0;n=0;end
 else case(ms)
 0:if(req)begin ack=1;base=addr;n=0;delay=25+(addr%32);ms=1;end
 1:if(delay==0)ms=2;else delay=delay-1;
 2:begin
  if(base+n<1440000 || base+n>=1985792)$fatal(1,"out of allocation%0d",base+n);
  data=memory[base+n-1440000];valid=1;
  if(n==255)begin ms=0;finish=1;end else n=n+1;
 end
 endcase
end
always @(negedge pc)begin
 tick=0;
 if(!rst)begin
  if(divider==39)begin tick=1;divider=0;end else divider=divider+1;
  if(fault)$fatal(1,"media fault row%0d frame%0d",dut.row_y,dut.row_frame);
  if(aa && tick)begin
   if(pcm!==memory[329728+sample])$fatal(1,"PCM%0d got%h expected%h",sample,pcm,memory[329728+sample]);
   sample=sample+1;
  end
  if(dut.started && dut.request_frame==108 && dut.level==256 && !dut.source_main && de)begin
   if(!dut.row_ready)$fatal(1,"row not ready at%0d,%0d",x,y);
   if(rgb!==golden[y*800+x])$fatal(1,"pixel%0d,%0d got%h expected%h",x,y,rgb,golden[y*800+x]);
   checked=checked+1;
  end
 end
end
initial begin
 $readmemh("D:/Code/anlu-FPGA/a_code/1-hdmi/108/run_td/108_v17_boot_20261015/package.hex",memory);$readmemh("D:/Code/anlu-FPGA/a_code/1-hdmi/108/run_td/108_v17_boot_20261015/final_rgb.hex",golden);
 repeat(10)@(negedge pc);rst=0;
 wait(dut.started);force dut.frame_index=7'd108;
 wait(done);
 if(sample!=216000 || checked<480000)$fatal(1,"incomplete PCM%0d pixels%0d",sample,checked);
 repeat(100)begin @(negedge pc);if(rgb!==24'h123456 && de)$fatal(1,"passthrough");end
 $display("V17_MEDIA_PASS PCM=%0d golden_pixels=%0d main_passthrough=1",sample,checked);$finish;
end
initial begin #1800000000;$fatal(1,"timeout started%0d row0%h row1%h state%0d",dut.started,dut.ready0_p2,dut.ready1_p2,dut.state);end
endmodule
