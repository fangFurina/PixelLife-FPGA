`timescale 1ns/1ps
module baud_width_case #(parameter PERIOD=434)(input clk,input rst_n);
    wire tick;
    reg [31:0] old_count=0;
    reg old_tick=0;
    baud_tick #(.CLK_FREQ_HZ(PERIOD),.BAUD_RATE(1)) dut(clk,rst_n,tick);
    always @(posedge clk or negedge rst_n)
        if(!rst_n) begin old_count<=0;old_tick<=0;end
        else if(old_count==PERIOD-1) begin old_count<=0;old_tick<=1;end
        else begin old_count<=old_count+1;old_tick<=0;end
    always @(negedge clk) if(rst_n)
        if(tick !== old_tick || dut.baud_cnt !== old_count)
            $fatal(1,"FAIL baud period=%0d",PERIOD);
endmodule
module tb_baud_width;
    reg clk=0,rst_n=0;
    always #5 clk=~clk;
    baud_width_case #(1) c1(clk,rst_n);
    baud_width_case #(2) c2(clk,rst_n);
    baud_width_case #(3) c3(clk,rst_n);
    baud_width_case #(256) c256(clk,rst_n);
    baud_width_case #(434) c434(clk,rst_n);
    initial begin
        repeat(3) @(negedge clk);rst_n=1;
        repeat(10000) @(negedge clk);rst_n=0;
        repeat(3) @(negedge clk);rst_n=1;
        repeat(10000) @(negedge clk);
        $display("BAUD_WIDTH_EQUIV PASS");$finish;
    end
endmodule
