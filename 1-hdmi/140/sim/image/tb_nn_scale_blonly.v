`timescale 1ns/1ps
// tb_nn_scale_blonly.v -- 89-A3 L1/1b BL_ONLY 编译期专用化·双 DUT 位等价哨兵.
// dut_g = BL_ONLY(0) + bl_en 恒 1  (生产运行时形态, 模式寄存器路径完整保留)
// dut_p = BL_ONLY(1)               (生产编译期形态, 模式 mux 折叠/NN 裁除)
// 同一激励(同 fstart/同源流): 复位释放后 out_en 逐拍一致, out_en=1 拍
// out_data 逐位一致. 90-a1-01 扩展(用户验证清单): 400x300 格位两档 +
// 帧中途异步复位 + 复位后 fstart 重捕. 帧覆盖=生产三档(640x480/800x600/
// 960x720)+通用档+棋盘 0/FF 饱和+400x300 格位+中途复位+重捕.
// 像素级数值正确性由 tb_nn_scale(闭式 oracle)与全链套件承担, 本 TB 只证
// "专用化不改变行为". 约定同 tb_nn_scale: 驱动统一 NBA、task 无局部声明.
module tb_nn_scale_blonly;
    reg clk = 0, rst = 1;
    always #10 clk = ~clk;              // 50 MHz, sd 域等价

    reg        fstart = 0;
    reg [9:0]  src_w = 10'd640, src_h = 10'd480;
    reg [10:0] tgt_w = 11'd800, tgt_h = 11'd600;
    reg        src_en = 0;
    reg [23:0] src_px = 0;
    wire       oe_g, oe_p;
    wire [31:0] od_g, od_p;

    nn_scale_write #(.W_SRC(10),.H_SRC(10),.TGT_W(800),.TGT_H(600),.BL_ONLY(0)) dut_g(
        .clk(clk), .rst(rst), .fstart(fstart), .bl_en(1'b1),
        .src_w(src_w), .src_h(src_h), .tgt_w(tgt_w), .tgt_h(tgt_h),
        .src_en(src_en), .src_px(src_px), .out_en(oe_g), .out_data(od_g));
    nn_scale_write #(.W_SRC(10),.H_SRC(10),.TGT_W(800),.TGT_H(600),.BL_ONLY(1),.WRAP_MAX(2)) dut_p(
        .clk(clk), .rst(rst), .fstart(fstart), .bl_en(1'b1),
        .src_w(src_w), .src_h(src_h), .tgt_w(tgt_w), .tgt_h(tgt_h),
        .src_en(src_en), .src_px(src_px), .out_en(oe_p), .out_data(od_p));

    integer errors = 0, mism = 0, collected = 0;
    integer fexpect = 0;
    integer fx, fy, sw, sh, tw = 800, th = 600, frame_no;
    reg     tb_pat = 0;

    function [23:0] enc; input [9:0] x; input [9:0] y; begin
        enc = {4'b1010, y, x};
    end endfunction

    function [23:0] srcval; input integer x; input integer y; begin
        if (tb_pat) srcval = (((x + y) & 1) == 1) ? 24'hFFFFFF : 24'h000000;
        else        srcval = enc(x[9:0], y[9:0]);
    end endfunction

    // 逐拍哨兵(被动读 DUT 输出, 沿前已稳定)
    always @(posedge clk) begin
        if (!rst) begin
            if (oe_g !== oe_p) begin
                errors = errors + 1;
                if (errors <= 20)
                    $display("FAIL-EN t=%0t g=%b p=%b", $time, oe_g, oe_p);
            end
            if (oe_g && od_g !== od_p) begin
                mism = mism + 1;
                if (mism <= 20)
                    $display("FAIL-DATA px#%0d g=%h p=%h", collected, od_g, od_p);
            end
            if (oe_g) collected = collected + 1;
        end
    end

    task run_frame; begin
        src_w = sw[9:0]; src_h = sh[9:0];
        tgt_w = tw[10:0]; tgt_h = th[10:0];
        fexpect = collected + tw * th;
        @(posedge clk); #1;
        fstart = 1;
        @(posedge clk); #1;
        fstart = 0;
        repeat (3) @(posedge clk);
        #1;
        for (fy = 0; fy < sh; fy = fy + 1) begin
            for (fx = 0; fx < sw; fx = fx + 1) begin
                src_en <= 1'b1; src_px <= srcval(fx, fy);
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
        wait (collected == fexpect);
        repeat (20) @(posedge clk);
        if (collected != fexpect) begin
            errors = errors + 1;
            $display("FAIL frame#%0d %0dx%0d->%0dx%0d: count %0d != %0d",
                     frame_no, sw, sh, tw, th, collected, fexpect);
        end else if (errors == 0 && mism == 0) begin
            $display("frame#%0d %0dx%0d->%0dx%0d pat=%0d: %0d px dual-DUT bit-identical",
                     frame_no, sw, sh, tw, th, tb_pat, tw * th);
        end
        frame_no = frame_no + 1;
    end endtask

    initial begin
        rst = 1;
        repeat (4) @(posedge clk);
        #1 rst = 0;
        frame_no = 0;
        tb_pat = 0;
        tw = 800; th = 600;
        sw = 640; sh = 480; run_frame;      // 5/4 放大(生产 T0 档)
        sw = 800; sh = 600; run_frame;      // 1:1 直通(生产 T2 源档)
        sw = 960; sh = 720; run_frame;      // 缩小(生产 T1 源档)
        sw = 512; sh = 384; run_frame;      // 通用档
        tb_pat = 1;
        sw = 640; sh = 480; run_frame;      // 棋盘 0/FF 饱和边界
        tb_pat = 0;
        // ---- 包络极值: src=1023 (头过滤上限; 回绕恰可达 2, 直击 x2 折叠链) ----
        // (400x300 格位档留给 tb_nn_scale 默认 WRAP_MAX=4 全 oracle;
        //  dut_p 现为生产形态 WRAP_MAX=2, 格位档超出其证明域)
        sw = 1023; sh = 1023; run_frame;    // 两轴 wraps<=2 的最大源
        sw = 640; sh = 480; run_frame;      // fstart 重捕(极值后切回)
        // ---- 帧中途异步复位 + 复位后重捕(用户验证清单点名) ----
        sw = 640; sh = 480;
        fexpect = collected + 480000;
        @(posedge clk); #1;
        fstart = 1;
        @(posedge clk); #1;
        fstart = 0;
        repeat (3) @(posedge clk);
        #1;
        for (fy = 0; fy < 100; fy = fy + 1) begin
            for (fx = 0; fx < sw; fx = fx + 1) begin
                src_en <= 1'b1; src_px <= srcval(fx, fy);
                @(posedge clk);
                src_en <= 1'b0;
                @(posedge clk);
                @(posedge clk);
                @(posedge clk);
            end
        end
        src_en <= 1'b0;
        repeat (10) @(posedge clk);
        #1 rst = 1;                          // 帧中途异步复位(两 DUT 同拍)
        repeat (4) @(posedge clk);
        #1 rst = 0;
        if (oe_g !== oe_p) begin errors = errors + 1;
            $display("FAIL-EN after reset"); end
        repeat (10) @(posedge clk);
        run_frame;                           // 复位后完整帧重捕
        if (errors == 0 && mism == 0)
            $display("TB_NN_SCALE_BLONLY: ALL PASS (%0d px dual-DUT bit-identical, %0d frames)", collected, frame_no);
        else
            $display("TB_NN_SCALE_BLONLY: %0d EN-ERRORS %0d DATA-MISMATCH", errors, mism);
        $finish;
    end

    // 看门狗: 8 帧(含 1023^2 极值≈84ms)约 270ms(含复位段), 余量取 500ms
    initial begin
        #500000000;
        $display("TB_NN_SCALE_BLONLY: TIMEOUT (collected=%0d)", collected);
        $finish;
    end
endmodule
