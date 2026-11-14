`timescale 1ns/1ps
module tb_rain_key6;
reg clk=0;always #5 clk=~clk;
reg rst=0,tick=0,fv=0,rv=0;reg [7:0] cmd=0,addr=0;
wire req;integer n=0,errors=0;
ir_keymap #(.ANIMATION(1)) dut(.clk(clk),.rst_n(rst),.us_tick(tick),.mode_audio(1'b0),
 .frame_valid(fv),.repeat_valid(rv),.key_addr(addr),.key_cmd(cmd),.poetry_req(req));
always @(negedge clk)if(req)n=n+1;
task press;input [7:0] c;begin @(negedge clk);cmd=c;fv=1;@(negedge clk);fv=0;repeat(4)@(negedge clk);end endtask
initial begin
 repeat(3)@(negedge clk);rst=1;press(8'h43);
 if(n!=0)errors=errors+1;
 rv=1;repeat(10)@(negedge clk);rv=0;press(8'h43);
 if(n!=0)errors=errors+1;
 press(8'h44);press(8'h43);if(n!=0)errors=errors+1;
 press(8'h07);press(8'h15);press(8'h09);if(n!=0)errors=errors+1;
 addr=1;press(8'h43);if(n!=0)errors=errors+1;
 if(errors==0)$display("RAIN_KEY6_PASS");else $fatal(1,"RAIN_KEY6_FAIL");$finish;
end
endmodule
