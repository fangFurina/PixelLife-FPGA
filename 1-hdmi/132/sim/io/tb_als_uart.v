`timescale 1ns/1ps
module tb_als_uart;
 reg clk=0,rst_n=0,a=0,v=0;reg [3:0] level=5;always #10 clk=~clk;
 wire start,busy,done,tick,tx;wire [7:0] data;
 uart_status_reporter #(.MINIMAL_DIAGNOSTICS(1),.AMBIENT_STATUS(1),.BOOT_CLKS(7),.BIT_ID(32'h30A0_0001)) rpt(
 .clk(clk),.rst_n(rst_n),.tx_busy(busy),.tx_done(done),.tx_start(start),.tx_data(data),.ev_code(8'd0),
 .ambient_status_auto(a),.ambient_status_valid(v),.ambient_status_level(level));
 baud_tick #(.CLK_FREQ_HZ(50000000),.BAUD_RATE(2500000)) baud(clk,rst_n,tick);
 uart_tx sender(clk,rst_n,tick,start,data,tx,busy,done);
 reg [8*43-1:0] initial_expected={"30_a0_01 boot, bit=30A00001",8'h0D,8'h0A,"ALS M N B=05",8'h0D,8'h0A};
 reg [8*14-1:0] expected;
 integer i,n=0,streams=0;reg [7:0] byte_rx;
 task receive;input integer len;input integer boot;begin
  for(n=0;n<len;n=n+1)begin
   @(negedge tx);#600;
   for(i=0;i<8;i=i+1)begin byte_rx[i]=tx;if(i<7)#400;end
   #400;if(tx!==1)$fatal(1,"bad UART stop");
   if(boot)begin if(byte_rx!==initial_expected[(42-n)*8+:8])$fatal(1,"initial byte %0d",n);end
   else if(byte_rx!==expected[(13-n)*8+:8])$fatal(1,"status byte %0d got %h",n,byte_rx);
  end
  streams=streams+1;
 end endtask
 initial begin
  repeat(4)@(negedge clk);rst_n=1;receive(43,1);
  #10000;if(start || busy)$fatal(1,"periodic ALS spam");
  expected={"ALS A V B=04",8'h0D,8'h0A};a=1;v=1;level=4;receive(14,0);
  #10000;expected={"ALS M V B=10",8'h0D,8'h0A};a=0;level=10;receive(14,0);
  #10000;expected={"ALS M N B=10",8'h0D,8'h0A};v=0;receive(14,0);
  #10000;if(start || busy)$fatal(1,"idle changed");
  $display("ALS_UART_PASS streams=%0d real_8N1 mode valid level change_only",streams);$finish;
 end
 initial begin #1000000;$fatal(1,"ALS UART timeout");end
endmodule
