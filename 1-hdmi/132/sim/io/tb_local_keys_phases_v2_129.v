`timescale 1ns/1ps
module tb_local_keys_phases_v2_129;
reg clk=0;always #10 clk=~clk;
reg rst_n=0,k3=1;wire event_next,event_mode;
integer n=0,j,oldn,errors=0;
time pressed,last_event,delay_ns,min_delay=64'h7fffffffffffffff,max_delay=0;
local_board_keys dut(.clk(clk),.rst_n(rst_n),.key3_n(k3),.key4_n(1'b1),
 .allow(1'b1),.next_event(event_next),.mode_event(event_mode));
always @(posedge clk)begin
 if(event_next)begin n=n+1;last_event=$time;end
 if(event_mode)begin errors=errors+1;$display("FAIL idle KEY4 event");end
end
initial begin
 repeat(8)@(negedge clk);rst_n=1;repeat(1100000)@(negedge clk);
 for(j=0;j<10;j=j+1)begin
  repeat(j*5001)@(negedge clk);oldn=n;k3=0;pressed=$time;
  repeat(999990)@(negedge clk);
  if(n!=oldn)begin errors=errors+1;$display("FAIL early phase=%0d",j);end
  repeat(55010)@(negedge clk);
  if(n!=oldn+1)begin errors=errors+1;$display("FAIL missing phase=%0d",j);end
  delay_ns=last_event-pressed;
  if(delay_ns<20000000 || delay_ns>21000200)begin errors=errors+1;$display("FAIL range %0t",delay_ns);end
  if(delay_ns<min_delay)min_delay=delay_ns;if(delay_ns>max_delay)max_delay=delay_ns;
  repeat(110000)@(negedge clk);
  if(n!=oldn+1)begin errors=errors+1;$display("FAIL repeat phase=%0d",j);end
  k3=1;repeat(1100000)@(negedge clk);
 end
 $display("DEBOUNCE_PHASE_PASS cases=10 errors=%0d min_ns=%0d max_ns=%0d",errors,min_delay,max_delay);
 if(errors)$fatal(1,"phase failed");$finish;
end
initial begin #600000000;$fatal(1,"watchdog");end
endmodule
