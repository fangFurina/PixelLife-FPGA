`timescale 1ns/1ps
module tb_boot_burst_reader;
reg mc=0,pc=0,rst=1;always #4 mc=~mc;always #12.5 pc=~pc;
reg req=0,bre=0;reg [20:0] ba=1440000;
wire ack,bak,bfin,bvalid,read_finish,app_en;
wire [20:0] app_addr;
reg [10:0] valid_pipe=0;
reg [31:0] d0,d1,d2,d3,d4,d5,d6,d7,d8,d9,d10;
wire [31:0] image_data;
wire image_en=!rst && !dut.read_buf.empty_flag;
integer i,full_commands=0,boot_commands=0,boot_returns=0,image_returns=0,txn=0;
reg boot_waiting=0;
frame_read_write #(.THUMBNAIL(1),.BOOT_READER(1)) dut(
 .rst(rst),.mem_clk(mc),.Sdr_init_done(!rst),.Sdr_init_ref_vld(1'b0),.Sdr_busy(1'b0),
 .App_rd_en(app_en),.App_rd_addr(app_addr),.Sdr_rd_en(valid_pipe[10]),.Sdr_rd_dout(d10),
 .read_clk(pc),.read_req(req),.read_req_ack(ack),.read_finish(read_finish),
 .read_addr_0(21'd0),.read_addr_1(21'd0),.read_addr_2(21'd0),.read_addr_3(21'd0),
 .read_addr_index(2'd0),.read_len(21'd4096),.read_en(image_en),.read_data(image_data),
 .write_clk(pc),.write_req(1'b0),.write_addr_0(21'd0),.write_addr_1(21'd0),
 .write_addr_2(21'd0),.write_addr_3(21'd0),.write_addr_index(2'd0),.write_len(21'd0),
 .write_en(1'b0),.write_data(32'd0),.thumb_mode(1'b0),.thumb_busy(1'b0),
 .thumb_req(1'b0),.thumb_addr(21'd0),.thumb_len(21'd0),
 .boot_req(bre),.boot_addr(ba),.boot_ack(bak),.boot_finish(bfin),.boot_valid(bvalid));
always @(posedge mc)begin
 if(rst)valid_pipe<=0;
 else begin
  valid_pipe<={valid_pipe[9:0],app_en};
  if(app_en)begin
   d0<=32'ha5000000+app_addr;
   if(app_addr>=1440000)begin
    if(app_addr!==1440000+boot_commands)$fatal(1,"boot command order %0d expected%0d",app_addr,1440000+boot_commands);
    boot_commands=boot_commands+1;
   end else begin
    if(app_addr!==full_commands)$fatal(1,"primary descriptor lost %0d expected%0d",app_addr,full_commands);
    full_commands=full_commands+1;
   end
  end
  d1<=d0;d2<=d1;d3<=d2;d4<=d3;d5<=d4;d6<=d5;d7<=d6;d8<=d7;d9<=d8;d10<=d9;
  if(bvalid)begin
   if(d10!==32'ha5000000+1440000+boot_returns)$fatal(1,"boot return mixed");
   boot_returns=boot_returns+1;
  end
 end
end
always @(posedge pc)if(image_en)begin
 #1;
 if(image_data!==32'ha5000000+image_returns)$fatal(1,"image FIFO mixed n%0d data%h",image_returns,image_data);
 image_returns=image_returns+1;
end
initial begin
 repeat(10)@(negedge pc);rst=0;
 // Inject one burst while the primary reader is idle, then interrupt a live frame.
 @(negedge mc);bre=1;wait(bak);@(negedge mc);bre=0;wait(bfin);
 @(negedge pc);req=1;wait(ack);@(negedge pc);req=0;
 for(i=1;i<8;i=i+1)begin
  repeat(73)@(negedge mc);ba=1440000+i*256;bre=1;
  wait(bak);@(negedge mc);bre=0;wait(bfin);
 end
 wait(image_returns==4096);repeat(30)@(negedge pc);
 if(full_commands!=4096 || boot_commands!=2048 || boot_returns!=2048)$fatal(1,"count mismatch");
 $display("BOOT_BURST_READER_PASS primary=4096 boot=2048 saved_address_resume=1 return_isolation=1");$finish;
end
initial begin #1000000;$fatal(1,"timeout primary%0d boot%0d image%0d state%0d",full_commands,boot_returns,image_returns,dut.frame_fifo_read_m0.state);end
endmodule
