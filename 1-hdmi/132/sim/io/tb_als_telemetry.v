`timescale 1ns/1ps
module tb_als_telemetry;
 reg clk=0,rst_n=0,a=0,v=0,sample=0;always #10 clk=~clk;
 reg [3:0] level=5,target=0;reg [15:0] raw=0,filt=0;
 wire start,busy,done,tick,tx;wire [7:0] data;
 uart_status_reporter #(.MINIMAL_DIAGNOSTICS(1),.AMBIENT_STATUS(1),.ALS_TELEMETRY(1),.BOOT_CLKS(7),.BIT_ID(32'h30A0_0001)) rpt(
 .clk(clk),.rst_n(rst_n),.tx_busy(busy),.tx_done(done),.tx_start(start),.tx_data(data),.ev_code(8'd0),
 .ambient_status_auto(a),.ambient_status_valid(v),.ambient_status_level(level),
 .ambient_sample(sample),.ambient_raw(raw),.ambient_filtered(filt),.ambient_target(target));
 baud_tick #(.CLK_FREQ_HZ(50000000),.BAUD_RATE(2500000)) baud(clk,rst_n,tick);
 uart_tx sender(clk,rst_n,tick,start,data,tx,busy,done);
 reg [8*62-1:0] boot={"30_a0_01 boot, bit=30A00001",8'h0D,8'h0A,"ALS M N B=05 R=0000 F=0000 T=00",8'h0D,8'h0A};
 reg [8*33-1:0] expected;reg [7:0] byte_rx;
 integer i,n=0,streams=0;
 task pulse;begin @(negedge clk);sample=1;@(negedge clk);sample=0;end endtask
 task receive;input integer len;input integer first;input integer inject;
 begin
  for(n=0;n<len;n=n+1)begin
   @(negedge tx);#600;
   for(i=0;i<8;i=i+1)begin byte_rx[i]=tx;if(i<7)#400;end
   #400;if(tx!==1)$fatal(1,"bad UART stop");
   if(first)begin if(byte_rx!==boot[(61-n)*8+:8])$fatal(1,"initial byte %0d got=%h",n,byte_rx);end
   else if(byte_rx!==expected[(32-n)*8+:8])$fatal(1,"telemetry idx=%0d got=%h",n,byte_rx);
   if(inject && n==12)begin raw=16'h0200;filt=16'h0150;target=5;pulse;end
  end
  streams=streams+1;
 end endtask
 initial begin
  repeat(4)@(negedge clk);rst_n=1;receive(62,1,0);#10000;
  @(negedge clk);a=1;v=1;level=4;target=4;raw=16'h000A;filt=16'h0008;sample=1;
  expected={"ALS A V B=04 R=000A F=0008 T=04",8'h0D,8'h0A};
  @(negedge clk);sample=0;receive(33,0,0);
  #10000;if(busy || start)$fatal(1,"duplicate sample print");
  pulse;receive(33,0,0); // identical samples still produce realtime updates
  #10000;raw=16'h1234;filt=16'h0456;target=6;
  expected={"ALS A V B=04 R=1234 F=0456 T=06",8'h0D,8'h0A};pulse;receive(33,0,1);
  expected={"ALS A V B=04 R=0200 F=0150 T=05",8'h0D,8'h0A};receive(33,0,0);
  #10000;if(busy || start)$fatal(1,"unexpected extra line");
  $display("ALS_TELEMETRY_PASS streams=%0d raw filtered target hex coherent repeat_sample queued_inflight",streams);$finish;
 end
 initial begin #2000000;$fatal(1,"telemetry timeout");end
endmodule
