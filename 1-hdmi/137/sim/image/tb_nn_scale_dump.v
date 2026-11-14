`timescale 1ns/1ps
// tb_nn_scale_dump.v -- 62-A1 三方独立链第 2 链: 单帧缩小(960x720->800x600,
// bl=1, enc(x,y) 编码图)把 RTL 输出逐像素落 .hex(每行一个 24bit 词, 光栅序),
// 供 _script_logs/nn_a1_oracle.py(第 3 链, Python 独立实现)比对 SHA。
// 模式与 tb_nn_scale frame#9 完全同激励(4cyc/px 喂图)。
module tb_nn_scale_dump;
    reg clk = 0, rst = 1;
    always #10 clk = ~clk;

    reg        fstart = 0;
    reg        bl_en = 1;
    reg [9:0]  src_w = 10'd960, src_h = 10'd720;
    reg [10:0] tgt_w = 11'd800, tgt_h = 11'd600;
    reg        src_en = 0;
    reg [23:0] src_px = 0;
    wire       out_en;
    wire [31:0] out_data;

    nn_scale_write #(.W_SRC(10),.H_SRC(10),.TGT_W(800),.TGT_H(600)) dut(
        .clk(clk), .rst(rst), .fstart(fstart),
        .bl_en(bl_en),
        .src_w(src_w), .src_h(src_h),
        .tgt_w(tgt_w), .tgt_h(tgt_h),
        .src_en(src_en), .src_px(src_px),
        .out_en(out_en), .out_data(out_data)
    );

    integer fx, fy, collected = 0;
    integer fd;

    function [23:0] enc; input [9:0] x; input [9:0] y; begin
        enc = {4'b1010, y, x};
    end endfunction

    initial begin
        fd = $fopen("nn_a1_dump.hex", "w");
        rst = 1;
        repeat (4) @(posedge clk);
        #1 rst = 0;
        @(posedge clk); #1; fstart = 1;
        @(posedge clk); #1; fstart = 0;
        repeat (3) @(posedge clk);
        #1;
        for (fy = 0; fy < 720; fy = fy + 1) begin
            for (fx = 0; fx < 960; fx = fx + 1) begin
                src_en <= 1'b1; src_px <= enc(fx[9:0], fy[9:0]);
                @(posedge clk);
                src_en <= 1'b0;
                @(posedge clk);
                src_en <= 1'b0;
                @(posedge clk);
                src_en <= 1'b0;
                @(posedge clk);
            end
        end
        src_en <= 1'b0;
        wait (collected == 480000);
        repeat (20) @(posedge clk);
        $fclose(fd);
        if (collected == 480000)
            $display("TB_NN_DUMP: 480000 px written to nn_a1_dump.hex");
        else
            $display("TB_NN_DUMP: FAIL count=%0d", collected);
        $finish;
    end

    always @(posedge clk) begin
        if (!rst && out_en) begin
            $fwrite(fd, "%06h\n", out_data[31:8]);
            collected = collected + 1;
        end
    end

    initial begin
        #500000000;
        $display("TB_NN_DUMP: TIMEOUT (collected=%0d)", collected);
        $finish;
    end
endmodule
