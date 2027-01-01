`timescale 1ns/1ps
module tb_local_keys_debounce_129;
reg clk=0;always #10 clk=~clk;
reg rst_n=0,k3=1,k4=1;wire n,m;
integer nc=0,mc=0;
local_board_keys dut(.clk(clk),.rst_n(rst_n),.key3_n(k3),.key4_n(k4),
 .allow(1'b1),.next_event(n),.mode_event(m));
always @(posedge clk)begin if(n)nc=nc+1;if(m)mc=mc+1;end
initial begin
 repeat(8)@(negedge clk);rst_n=1;repeat(1100000)@(negedge clk);
 if(nc || mc)$fatal(1,"idle produced event");
 k3=0;repeat(990000)@(negedge clk);
 if(nc)$fatal(1,"debounce shorter than 20ms");
 repeat(65000)@(negedge clk);
 if(nc!=1)$fatal(1,"20ms press not accepted");
 repeat(1100000)@(negedge clk);
 if(nc!=1)$fatal(1,"hold repeated");
 k3=1;repeat(1100000)@(negedge clk);
 k4=0;repeat(1100000)@(negedge clk);
 if(mc!=1)$fatal(1,"KEY4 normal press");
 $display("LOCAL_KEYS_DEBOUNCE_PASS minimum_ms=20 maximum_ms=21 next=%0d mode=%0d",nc,mc);$finish;
end
initial begin #200000000;$fatal(1,"watchdog");end
endmodule
