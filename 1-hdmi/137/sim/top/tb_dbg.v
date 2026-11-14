`timescale 1ns/1ps
module tb_dbg;
    reg clk = 0, rst = 1;
    always #10 clk = ~clk;
    reg fstart = 0, bl_en = 0, src_en = 0;
    reg [9:0] src_w = 10'd640, src_h = 10'd480;
    reg [23:0] src_px = 0;
    wire out_en; wire [31:0] out_data;
    nn_scale_write #(.W_SRC(10),.H_SRC(10),.TGT_W(800),.TGT_H(600)) dut(
        .clk(clk), .rst(rst), .fstart(fstart), .bl_en(bl_en),
        .src_w(src_w), .src_h(src_h), .tgt_w(11'd800), .tgt_h(11'd600),
        .src_en(src_en), .src_px(src_px),
        .out_en(out_en), .out_data(out_data));
    integer fx, fy, n = 0;
    initial begin
        rst = 1; repeat (4) @(posedge clk); rst = 0;
        bl_en = 1;
        @(posedge clk); #1; fstart = 1; @(posedge clk); #1; fstart = 0;
        repeat (3) @(posedge clk);
        for (fy = 0; fy < 480; fy = fy + 1) begin
            for (fx = 0; fx < 640; fx = fx + 1) begin
                src_en <= 1'b1; src_px <= {4'b1010, fy[9:0], fx[9:0]};
                @(posedge clk); src_en <= 1'b0; @(posedge clk);
            end
        end
        src_en <= 0;
        #300000;
        $display("DEBUG_DONE n=%0d", n);
        $finish;
    end
    always @(posedge clk) begin
        if (dut.bl_emitting && !dut.bl_tail && n < 40) begin
            n = n + 1;
            $display("c%0d f=%b sc=%0d acc=%0d a6d=%0d a6q=%0d q0a=%h px00B=%0d px01B=%0d h_tb=%0d outp=%h oe=%b",
                     n, dut.bl_fetch, dut.sc_bl, dut.bl_acc_h, dut.a6_d, dut.a6_q,
                     dut.q0a, dut.px00[7:0], dut.px01[7:0], dut.h_tb, dut.bl_out_px, out_en);
        end
    end
endmodule
