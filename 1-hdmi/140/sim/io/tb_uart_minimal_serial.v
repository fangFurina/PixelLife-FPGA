`timescale 1ns/1ps
module tb_uart_minimal_serial;
 reg clk=0,rst_n=0;
 always #10 clk=~clk;
 wire start,busy,done,tick,tx;wire [7:0] data;
 uart_status_reporter #(.MINIMAL_DIAGNOSTICS(1),.BOOT_CLKS(7),.BIT_ID(32'h30A0_0001)) rpt(
 .clk(clk),.rst_n(rst_n),.tx_busy(busy),.tx_done(done),.tx_start(start),.tx_data(data),.ev_code(8'd7));
 baud_tick #(.CLK_FREQ_HZ(50000000),.BAUD_RATE(2500000)) baud(clk,rst_n,tick);
 uart_tx sender(clk,rst_n,tick,start,data,tx,busy,done);
 reg [8*53-1:0] expected={"30_a0_01 boot, bit=30A00001",8'h0D,8'h0A,
 "ERR=01",8'h0D,8'h0A,"ERR=02",8'h0D,8'h0A,"ERR=03",8'h0D,8'h0A};
 integer i,n=0; reg [7:0] received;
 initial begin
  repeat(4)@(negedge clk);rst_n=1;
  while(n<53)begin
   @(negedge tx);#600;
   for(i=0;i<8;i=i+1)begin received[i]=tx;if(i<7)#400;end
   #400;if(tx!==1'b1)$fatal(1,"bad stop bit");
   if(received!==expected[(52-n)*8+:8])$fatal(1,"serial byte idx=%0d got=%h",n,received);
   n=n+1;
  end
  #10000;if(!tx)$fatal(1,"idle is not high");
  $display("UART_MINIMAL_SERIAL_PASS bytes=%0d real_baud_tick real_uart_tx",n);$finish;
 end
 initial begin #1000000;$fatal(1,"serial timeout");end
endmodule
