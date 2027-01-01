`timescale 1ns/1ps
module tb_actual_reminder;
reg clk=0;always #10 clk=~clk;reg rst=1,en=0;reg [7:0] data=0;wire done,ok;wire [15:0] off;
reg [7:0] mem[0:1023];integer n;reg seen=0;
wav_parse d(.clk(clk),.rst(rst),.byte_en(en),.byte_data(data),.window_end(1'b0),.done(done),.ok(ok),.data_off(off));
always @(posedge clk)if(done)begin if(!ok || off!=44)$fatal(1,"actual reminder format");seen=1;end
initial begin $readmemh("../run_td/99_pomodoro/reminder_header.hex",mem);
repeat(3)@(negedge clk);rst=0;
for(n=0;n<1024;n=n+1)begin @(negedge clk);en=1;data=mem[n];end
@(negedge clk);en=0;repeat(4)@(negedge clk);if(!seen)$fatal(1,"not parsed");
$display("ACTUAL_REMINDER WAV_PARSE PASS data_off=44");$finish;end endmodule
