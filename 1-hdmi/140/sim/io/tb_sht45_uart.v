
`timescale 1ns/1ps
module tb_sht45_uart;
 reg clk=0,rst_n=0,sample=0,valid=1,neg=0,done=0;always #10 clk=~clk;
 reg [15:0] t=16'h0253,h=16'h0568,rt=16'h6666,rh=16'h8080;
 reg [3:0] err=0;wire start;wire [7:0] data;
 uart_status_reporter #(.MINIMAL_DIAGNOSTICS(1),.TH_TELEMETRY(1),.BOOT_CLKS(7),.BIT_ID(32'h30A0_0001)) dut(
 .clk(clk),.rst_n(rst_n),.tx_busy(1'b0),.tx_done(done),.tx_start(start),.tx_data(data),.ev_code(8'd0),
 .th_sample(sample),.th_valid(valid),.th_negative(neg),.th_temp_bcd(t),.th_hum_bcd(h),.th_raw_t(rt),.th_raw_h(rh),.th_error(err),
 .ambient_sample(1'b1),.ambient_raw(16'h1234),.ambient_filtered(16'h2222),.ambient_target(4'd9),
 .ambient_status_auto(1'b1),.ambient_status_valid(1'b1),.ambient_status_level(4'd9));
 reg [8*29-1:0] boot={"30_a0_01 boot, bit=30A00001",8'h0D,8'h0A};
 reg [8*45-1:0] expected;integer i,lines=0;
 task pulse;begin @(negedge clk);sample=1;@(negedge clk);sample=0;end endtask
 task receive;input integer n;input integer first;input integer inject;
 begin for(i=0;i<n;i=i+1)begin
  wait(start);#1;
  if(data!==(first?boot[(28-i)*8+:8]:expected[(44-i)*8+:8]))$fatal(1,"UART idx=%0d got=%h",i,data);
  if(inject && i==12)begin t=16'h0012;h=16'h1000;neg=1;rt=0;rh=16'hFFFF;sample=1;end
  if(inject && i==14)err=3; // Working error changes without a new completed sample.
  @(negedge clk);done=0;repeat(3)@(negedge clk);sample=0;done=1;@(negedge clk);done=0;
 end lines=lines+1;end endtask
 initial begin repeat(4)@(negedge clk);rst_n=1;receive(29,1,0);
  expected={"TH V T=+025.3C H=056.8% RT=6666 RH=8080 E=0",8'h0D,8'h0A};pulse;receive(45,0,1);
  expected={"TH V T=-001.2C H=100.0% RT=0000 RH=FFFF E=0",8'h0D,8'h0A};receive(45,0,0);
  err=0;pulse;receive(45,0,0);
  valid=0;err=2;expected={"TH N T=-----C H=---.-% RT=0000 RH=FFFF E=2",8'h0D,8'h0A};
  // Invalid output retains punctuation/sign; all digit slots become '-'.
  expected={"TH N T=----.-C H=---.-% RT=0000 RH=FFFF E=2",8'h0D,8'h0A};
  // sign is still negative, followed by three unavailable digits.
  pulse;receive(45,0,0);repeat(30)@(negedge clk);if(start)$fatal(1,"ALS leaked");
  $display("SHT45_UART_PASS lines=%0d snapshots queued repeated offline ALS_disabled",lines);$finish;
 end
 initial begin #1000000;$fatal(1,"UART timeout");end
endmodule
