`timescale 1ns/1ps
/*********************************************************************
 * tb_disp_state_track.v -- 41-S1 单元 TB：显示状态统一提交
 *
 * A1 复位默认        : 三域复位后 w/h=640x480、idx=0
 * A2 swap 前不生效   : staged 装入新帧、>=10 个 video 拍不发 swap -> 仍 640x480/0
 * A3 swap 后生效     : 1 拍 swap -> 800x600，<=2 拍内稳定
 * A4 两次写一次 swap : 取最后一次（与"写进同一区域的最后一张"一致）
 * A5 多比特 CDC 安全 : staged 变化后 >=3 video 拍再 swap -> 只允许旧值或新值,
 *                      宽/高不得出现位错配(如 800x480)
 * A6 图号跟随 swap   : idx 新值 staged、>=10 sys 拍不发 swap -> idx_sys 仍旧值;
 *                      swap 后 <=2 sys 拍稳定为新值
 * A7 图号跨 sys 安全 : staged 变化后全程 idx_sys 只允许旧值或新值
 * A8 legacy 旁路     : bypass=1 时帧写完(busy 落)单独生效（无 swap）；bypass=0
 *                      时帧写完不生效（引擎模式纪律）
 * 时钟三域异周期异相: clk_sd 20ns(50M) / clk_vid 25ns(40M) / clk_sys 20ns 相位+7ns
 *********************************************************************/
module tb_disp_state_track;
    reg clk_sd  = 1'b0;
    reg clk_vid = 1'b0;
    reg clk_sys = 1'b0;
    always #10 clk_sd  = ~clk_sd;
    always #12.5 clk_vid = ~clk_vid;
    initial begin clk_sys = 1'b0; #7; forever #10 clk_sys = ~clk_sys; end

    reg        rst_sd  = 1'b0;     // 高有效
    reg        rst_n   = 1'b0;     // 低有效(video)
    reg        rst_sys = 1'b0;     // 低有效(sys)
    reg        busy    = 1'b0;
    reg [15:0] w_sd    = 16'd640;
    reg [15:0] h_sd    = 16'd480;
    reg [3:0]  idx_sd  = 4'd0;
    reg        swap    = 1'b0;
    reg        bypass  = 1'b0;

    wire [15:0] w_vid, h_vid;
    wire [3:0]  idx_sys;

    disp_state_track dut (
        .clk_sd(clk_sd), .rst_sd(rst_sd),
        .busy(busy), .w_sd(w_sd), .h_sd(h_sd), .idx_sd(idx_sd),
        .clk_vid(clk_vid), .rst_n(rst_n), .swap(swap), .bypass(bypass),
        .w_vid(w_vid), .h_vid(h_vid),
        .clk_sys(clk_sys), .rst_sys(rst_sys), .idx_sys(idx_sys)
    );

    integer errors = 0;
    integer k;
    reg [15:0] exp_w, exp_h;
    reg [3:0]  exp_i;

    task do_reset;
        begin
            rst_sd = 1'b1; rst_n = 1'b0; rst_sys = 1'b0;
            busy = 1'b0; swap = 1'b0; bypass = 1'b0;
            w_sd = 16'd640; h_sd = 16'd480; idx_sd = 4'd0;
            repeat (10) @(posedge clk_vid);
            rst_sd = 1'b0; rst_n = 1'b1; rst_sys = 1'b1;
            repeat (10) @(posedge clk_vid);
        end
    endtask

    // 模拟一次帧加载: busy 拉高 n_sd 拍(值已稳定), 拉低 = 帧写完
    task frame_load;
        input integer n_sd;
        begin
            busy = 1'b1;
            repeat (n_sd) @(posedge clk_sd);
            busy = 1'b0;               // frame_done
            @(posedge clk_sd);
        end
    endtask

    task pulse_swap;
        begin
            @(posedge clk_vid);
            swap = 1'b1;
            @(posedge clk_vid);
            swap = 1'b0;
        end
    endtask

    task chk;
        input [15:0] gw, gh;
        input [3:0]  gi;
        input [255:0] tag;
        begin
            if (w_vid !== gw || h_vid !== gh) begin
                errors = errors + 1;
                $display("FAIL %0s: w/h got=%0dx%0d exp=%0dx%0d (t=%0t)", tag, w_vid, h_vid, gw, gh, $time);
            end else if (gi !== 4'hx) begin
                if (idx_sys !== gi) begin
                    errors = errors + 1;
                    $display("FAIL %0s: idx got=%0d exp=%0d (t=%0t)", tag, idx_sys, gi, $time);
                end
            end
        end
    endtask

    // ---------------- A5/A7 连续监视器 ----------------
    reg      mon_on = 1'b0;
    reg [15:0] mon_ow, mon_oh;
    reg [3:0]  mon_oi;
    always @(posedge clk_vid) begin
        if (mon_on && rst_n) begin
            if ((w_vid !== mon_ow || h_vid !== mon_oh)) begin
                // 只允许整对一起切换到"已登记的合法对"
                if (!((w_vid == 16'd640 && h_vid == 16'd480) ||
                      (w_vid == 16'd800 && h_vid == 16'd600) ||
                      (w_vid == 16'd1024 && h_vid == 16'd768))) begin
                    errors = errors + 1;
                    $display("FAIL A5 bit-mix pair w=%0d h=%0d (t=%0t)", w_vid, h_vid, $time);
                end
            end
            mon_ow = w_vid; mon_oh = h_vid;
        end
    end
    reg       mon_i_on = 1'b0;
    reg [3:0] mon_oi2;
    always @(posedge clk_sys) begin
        if (mon_i_on && rst_sys) begin
            if (idx_sys !== mon_oi2) begin
                if (!(idx_sys <= 4'd3)) begin   // 本 TB 登记过的图号只有 0..3
                    errors = errors + 1;
                    $display("FAIL A7 illegal idx=%0d (t=%0t)", idx_sys, $time);
                end
            end
            mon_oi2 = idx_sys;
        end
    end

    initial begin
        $display("=== tb_disp_state_track start ===");
        mon_ow = 16'd640; mon_oh = 16'd480; mon_oi2 = 4'd0;
        mon_on = 1'b1; mon_i_on = 1'b1;

        // ---------------- A1 复位默认 ----------------
        do_reset;
        repeat (20) @(posedge clk_vid);
        chk(16'd640, 16'd480, 4'd0, "A1 reset-defaults");

        // ---------------- A2 swap 前不生效 ----------------
        w_sd = 16'd800; h_sd = 16'd600; idx_sd = 4'd1;
        frame_load(37);
        repeat (12) @(posedge clk_vid);
        chk(16'd640, 16'd480, 4'd0, "A2 held-before-swap");

        // ---------------- A3 swap 后生效 ----------------
        pulse_swap;
        repeat (2) @(posedge clk_vid);
        chk(16'd800, 16'd600, 4'd1, "A3 applied-after-swap");
        repeat (20) @(posedge clk_vid);
        chk(16'd800, 16'd600, 4'd1, "A3 stable");
        // 无新 staged 的 swap 幂等
        pulse_swap;
        repeat (2) @(posedge clk_vid);
        chk(16'd800, 16'd600, 4'd1, "A3b idempotent-swap");

        // ---------------- A4 两次写一次 swap -> 取最后一次 ----------------
        w_sd = 16'd1024; h_sd = 16'd768; idx_sd = 4'd2;
        frame_load(23);
        repeat (6) @(posedge clk_vid);
        w_sd = 16'd640; h_sd = 16'd480; idx_sd = 4'd3;
        frame_load(29);                       // 其间无 swap
        repeat (10) @(posedge clk_vid);
        chk(16'd800, 16'd600, 4'd1, "A4 still-old-before-swap");
        pulse_swap;
        repeat (2) @(posedge clk_vid);
        chk(16'd640, 16'd480, 4'd3, "A4 last-wins-after-swap");

        // ---------------- A5 多比特 CDC：随机等待(>=3 拍)后 swap，只允许整对 ----------------
        for (k = 0; k < 6; k = k + 1) begin
            if (k[0]) begin w_sd = 16'd800;  h_sd = 16'd600;  idx_sd = 4'd1; end
            else      begin w_sd = 16'd1024; h_sd = 16'd768;  idx_sd = 4'd2; end
            frame_load(13 + k * 7);
            repeat (3 + k) @(posedge clk_vid);   // >=3 拍
            pulse_swap;
            repeat (4) @(posedge clk_vid);
        end
        chk(16'd800, 16'd600, 4'd1, "A5 final");   // 末轮 k=5 为奇 -> (800,600,1)

        // ---------------- A6 图号跟随 swap：swap 前不变、swap 后 <=2 sys 拍 ----------------
        w_sd = 16'd800; h_sd = 16'd600; idx_sd = 4'd1;
        frame_load(19);
        repeat (30) @(posedge clk_sys);        // >=10 个 sys 拍不发 swap
        if (idx_sys !== 4'd1) begin            // A5 末轮已把 idx 推到 1
            errors = errors + 1;
            $display("FAIL A6 pre: idx_sys=%0d exp=1", idx_sys);
        end
        idx_sd = 4'd3;
        frame_load(11);
        repeat (30) @(posedge clk_sys);
        if (idx_sys !== 4'd1) begin
            errors = errors + 1;
            $display("FAIL A6 held: idx_sys=%0d exp=1", idx_sys);
        end
        pulse_swap;
        repeat (2) @(posedge clk_vid);   // swap -> di(video 寄存) 1 拍
        repeat (2) @(posedge clk_sys);   // di -> idx_sys 2FF 2 拍
        if (idx_sys !== 4'd3) begin
            errors = errors + 1;
            $display("FAIL A6 applied: idx_sys=%0d exp=3", idx_sys);
        end
        chk(16'd800, 16'd600, 4'd3, "A6 pair");

        // ---------------- A8 legacy 旁路 ----------------
        // 引擎模式(bypass=0)：帧写完不生效
        w_sd = 16'd1024; h_sd = 16'd768; idx_sd = 4'd2;
        bypass = 1'b0;
        frame_load(17);
        repeat (12) @(posedge clk_vid);
        chk(16'd800, 16'd600, 4'd3, "A8a engine-no-apply-on-done");
        // legacy(bypass=1)：帧写完即生效（无 swap）
        bypass = 1'b1;
        frame_load(17);
        repeat (12) @(posedge clk_vid);
        chk(16'd1024, 16'd768, 4'd2, "A8b legacy-applies-on-done");
        bypass = 1'b0;

        if (errors == 0) $display("TEST_PASS tb_disp_state_track all_checks");
        else             $display("TEST_FAIL tb_disp_state_track errors=%0d", errors);
        $finish;
    end

    initial begin
        #20_000_000;
        $display("TEST_FAIL tb_disp_state_track TIMEOUT");
        $finish;
    end
endmodule
