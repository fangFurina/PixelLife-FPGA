`timescale 1ns/1ps
module tb_uart_minimal;
 reg clk=0,rst_n=0,busy=0,done=0;
 always #10 clk=~clk;
 reg [7:0] faults=0;
 wire start,ack;wire [7:0] data;
 uart_status_reporter #(.MINIMAL_DIAGNOSTICS(1),.BOOT_CLKS(7),.BIT_ID(32'h30A0_0001)) dut(
 .clk(clk),.rst_n(rst_n),.tx_busy(busy),.tx_done(done),.tx_start(start),.tx_data(data),
 .ev_code(faults),.ev_ack(ack));
 wire disabled_start; wire [7:0] disabled_data;
 uart_status_reporter #(.MINIMAL_DIAGNOSTICS(1),.UART_EN(0),.BOOT_CLKS(1)) disabled(
 .clk(clk),.rst_n(rst_n),.tx_busy(1'b0),.tx_done(1'b0),.tx_start(disabled_start),.tx_data(disabled_data),.ev_code(faults));
 reg [8*53-1:0] expected={"30_a0_01 boot, bit=30A00001",8'h0D,8'h0A,
 "ERR=01",8'h0D,8'h0A,"ERR=02",8'h0D,8'h0A,"ERR=03",8'h0D,8'h0A};
 integer count=0,delay=0,errors=0,cycles=0,round=0;
 reg [7:0] held;
 always @(posedge clk) begin
  #1;cycles=cycles+1;
  if(rst_n)begin
   if(disabled_start || ack)$fatal(1,"unexpected disabled start or legacy ACK");
   if(start)begin
    if(busy)$fatal(1,"start while busy");
    if(count>=53 || data!==expected[(52-count)*8+:8])begin
     $display("BYTE FAIL idx=%0d got=%h",count,data);errors=errors+1;
    end
    held=data;count=count+1;busy=1;delay=5+(count%17);
   end else if(busy)begin
    if(data!==held)$fatal(1,"data changed in flight");
    if(delay==0)begin busy=0;done=1;end else delay=delay-1;
   end else done=0;
  end
 end
 initial begin
  repeat(4)@(negedge clk);rst_n=1;faults=7;
  wait(count==53);repeat(500)@(negedge clk);
  if(count!=53 || errors)$fatal(1,"bad first stream");
  // Repeat levels and rising/falling inputs never repeat sticky categories.
  faults=0;repeat(20)@(negedge clk);faults=7;repeat(100)@(negedge clk);
  if(count!=53)$fatal(1,"repeated error spam");
  // Mid-transaction reset must cancel and restart the complete banner.
  rst_n=0;busy=0;done=0;count=0;faults=7;
  repeat(4)@(negedge clk);rst_n=1;
  wait(count==8);@(negedge clk);rst_n=0;busy=0;done=0;count=0;
  repeat(4)@(negedge clk);rst_n=1;
  wait(count==53);repeat(200)@(negedge clk);
  if(errors)$fatal(1,"minimal UART mismatch");
  $display("UART_MINIMAL_PASS boot+3_errors reset backpressure disabled cycles=%0d",cycles);$finish;
 end
 initial begin #1000000;$fatal(1,"timeout");end
endmodule
