`timescale 1ns/1ps
module tb_boot_shared_reader;
reg clk=0;always #4 clk=~clk;
reg rst=1,br=1,lr=1,ack=0,finish=0,valid=0;
wire req,busy,ba,bf,bv,la,lf,lv;wire [20:0] addr,len;
boot_shared_reader dut(clk,rst,br,21'd1440256,lr,21'd480000,21'd1024,
 req,addr,len,ack,finish,valid,ba,bf,bv,la,lf,lv,busy);
integer transactions=0,boot_count=0,legacy_count=0,i,n;
reg owner,old_owner=0;
initial begin
 repeat(4)@(negedge clk);rst=0;
 repeat(40)begin
  wait(req);@(negedge clk);owner=addr==1440256;
  if(addr!==(owner ? 21'd1440256:21'd480000) || len!==(owner ? 21'd256:21'd1024))$fatal(1,"descriptor");
  if(transactions>0 && owner===old_owner)$fatal(1,"starved client");
  repeat(transactions%7+1)@(negedge clk);
  ack=1;#1;
  if(ba!==owner || la===owner)$fatal(1,"ACK isolation");
  @(negedge clk);ack=0;
  for(n=0;n<(owner ? 256:1024);n=n+1)begin
   valid=1;#1;if(bv!==owner || lv===owner)$fatal(1,"data isolation");
   @(negedge clk);
  end
  valid=0;finish=1;#1;if(bf!==owner || lf===owner)$fatal(1,"finish isolation");
  @(negedge clk);finish=0;
  if(owner)boot_count=boot_count+1;else legacy_count=legacy_count+1;
  old_owner=owner;transactions=transactions+1;
 end
 br=0;lr=0;repeat(10)@(negedge clk);
 if(busy || req)$fatal(1,"bus not retired");
 $display("BOOT_SHARED_READER_PASS boot=%0d legacy=%0d descriptor_and_data_isolation=1",boot_count,legacy_count);$finish;
end
initial begin #1000000;$fatal(1,"timeout");end
endmodule
