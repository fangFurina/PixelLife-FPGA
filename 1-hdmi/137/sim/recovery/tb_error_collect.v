`timescale 1ns/1ps
/*********************************************************************
 * tb_error_collect.v -- D03 S1 第一关: 只读采集器单元 TB
 *   用例: 自检行 / 11 个错误码逐一(含计数累加; 48-S2 扩 0x04/0x11 两槽)
 *         / 零误报(正常序列)
 *         / 事件在途时同码再次命中 -> 补发一行(count 累加不失真)
 *
 * 43-S1 修复(2026-09-12): 42-S3c 给 error_collect 加了第 9 个输入端口 `cfg_oor`
 *   (0x51 CFG_PRD 槽), 但本 TB **没有跟上** —— cfg_oor 悬空 = z, 经 2FF 与
 *   sel_idx 优先级编码器扩散成 X, 于是 ev_code 变成 8'hxx, 13 条断言全挂
 *   (42 定稿上复跑同样 13 错 ⇒ 与 43-S1 无关, 是 42 时代遗留)。
 *   处置: 接上 cfg_oor 并**补一条 0x51 用例**(该槽此前完全无覆盖)。
 *   教训: RTL 加端口必须同步 TB; 而 TB 只有被纳入回归才算存在 ——
 *         D03 套件自 39 之后就没再跑过, 所以这个洞在 40/41/42 一路带病。
 *   采集器跑 sd_clk 域, 上报在 clk 域; 两时钟同频异相(7ns)以走真实 CDC 路径。
 *   接收侧为本 TB 的"假上报器": 检查 code/cnt 后回 ev_ack 单拍。
 *********************************************************************/
module tb_error_collect;
    localparam integer SELF_CLKS = 400;      // 仿真加速(实参 150ms -> 8us)
    localparam integer TR_STUCK  = 200;      // 仿真加速(实参 10s -> 4us)

    reg clk    = 1'b0;
    reg sd_clk = 1'b0;
    reg rst_n  = 1'b0;

    always #10 clk = ~clk;
    initial begin sd_clk = 1'b0; #7; forever #10 sd_clk = ~sd_clk; end

    // ---- 被观测只读量 ----
    reg [3:0] t_state = 4'd1;
    reg [4:0] t_dbg   = 5'd7;
    reg [3:0] t_skip  = 4'd0;
    reg       t_wavd  = 1'b0;
    reg [2:0] t_tr    = 3'd0;
    reg       t_oor   = 1'b0;   // 43-S1: cfg_oor (轮播周期越界电平, clk 域准静态)
    reg       t_trunc = 1'b0;   // 48-S2: bmp_trunc (1 拍脉冲, sd 域)
    reg [2:0] t_berr  = 3'd0;   // 48-S2: bmp_error (0=无 1=头坏 2=短链 3=超时, 进 IDLE 自清)
    wire [7:0] ev_code;
    wire [11:0] ev_cnt;
    reg        ev_ack = 1'b0;

    integer errors = 0;
    integer i, to;

    error_collect #(
        .SELF_CLKS(SELF_CLKS), .TR_STUCK_CLKS(TR_STUCK), .EV_EN(1'b1)
    ) u_dut (
        .clk(clk), .rst_n(rst_n), .sd_clk(sd_clk),
        .sd_state_code(t_state), .sd_dbg_state(t_dbg), .sd_dbg_skip(t_skip),
        .sd_wav_scan_done(t_wavd), .sd_tr_dbg(t_tr),
        .cfg_oor(t_oor),
        .sd_bmp_trunc(t_trunc), .sd_bmp_error(t_berr),
        .ev_req(ev_req), .ev_code(ev_code), .ev_cnt(ev_cnt), .ev_ack(ev_ack)
    );

    // 等一个事件, 校验 code/cnt, 然后回 ack
    task get_ev;
        input [7:0]  exp_code;
        input [11:0] exp_cnt;
        input [8*24-1:0] tag;
        begin
            to = 0;
            while (ev_req !== 1'b1 && to < 100000) begin @(posedge clk); to = to + 1; end
            if (ev_req !== 1'b1) begin
                errors = errors + 1;
                $display("FAIL %0s: no event (expect code=%02x cnt=%03x)", tag, exp_code, exp_cnt);
            end else begin
                if (ev_code !== exp_code || ev_cnt !== exp_cnt) begin
                    errors = errors + 1;
                    $display("FAIL %0s: got code=%02x cnt=%03x  expect code=%02x cnt=%03x",
                             tag, ev_code, ev_cnt, exp_code, exp_cnt);
                end else begin
                    $display("OK   %0s: EV CODE=%02x CNT=%03x", tag, ev_code, ev_cnt);
                end
                @(posedge clk); @(posedge clk);
                ev_ack = 1'b1; @(posedge clk); ev_ack = 1'b0;
                @(posedge clk); @(posedge clk);
            end
        end
    endtask

    // 静默窗口: n 个 clk 内不得有任何事件
    task no_ev;
        input [8*24-1:0] tag;
        begin
            for (i = 0; i < 300; i = i + 1) begin
                @(posedge clk);
                if (ev_req === 1'b1) begin
                    errors = errors + 1;
                    $display("FAIL %0s: UNEXPECTED event code=%02x cnt=%03x", tag, ev_code, ev_cnt);
                    ev_ack = 1'b1; @(posedge clk); ev_ack = 1'b0;
                    i = 400;   // 跳出
                end
            end
        end
    endtask

    task wait_sd;   // 等若干 sd 拍让采集侧看到新值
        input integer n;
        begin #(n * 20); end
    endtask

    initial begin
        $display("=== tb_error_collect start ===");
        rst_n = 1'b0;
        #300;
        rst_n = 1'b1;

        // ---- 1) 开机自检行 ----
        get_ev(8'h00, 12'h000, "self-test");
        no_ev("idle-after-boot");

        // ---- 2) state_code: 1 -> a (BMP_ERRA) ----
        t_state = 4'hA;
        get_ev(8'h0A, 12'h001, "erra-1st");

        // ---- 3) state_code: a -> b (BMP_ERRB) ----
        t_state = 4'hB;
        get_ev(8'h0B, 12'h001, "errb-1st");

        // ---- 4) state_code: b -> 1 (无事件) ----
        t_state = 4'd1;
        wait_sd(20);
        no_ev("state-b-to-idle");

        // ---- 5) state_code: 1 -> 0 (SD_REINIT) ----
        t_state = 4'd0;
        get_ev(8'h10, 12'h001, "reinit-1st");

        // ---- 6) state_code: 0 -> 2 (无事件) ----
        t_state = 4'd2;
        wait_sd(20);
        no_ev("state-0-to-read");

        // ---- 7) dbg_skip: 0 -> 1 -> 3 -> 0 (递增计数, 归零不报) ----
        t_skip = 4'd1;
        get_ev(8'h02, 12'h001, "skip-1st");
        t_skip = 4'd3;
        get_ev(8'h02, 12'h002, "skip-2nd");
        t_skip = 4'd0;
        wait_sd(20);
        no_ev("skip-reset-to-0");

        // ---- 8) dbg_state: -> 0x1F (BMP_WD) 两次 ----
        t_dbg = 5'h1F;
        get_ev(8'h01, 12'h001, "bmp-wd-1st");
        t_dbg = 5'd7;
        wait_sd(20);
        no_ev("dbg-back-to-7");
        t_dbg = 5'h1F;
        get_ev(8'h01, 12'h002, "bmp-wd-2nd");
        t_dbg = 5'd7;
        wait_sd(20);

        // ---- 9) wav_scan_done: 0 -> 1 (无事件) -> 0 (WAV_ABORT) ----
        t_wavd = 1'b1;
        wait_sd(20);
        no_ev("wav-scan-done-rise");
        t_wavd = 1'b0;
        get_ev(8'h30, 12'h001, "wav-abort");

        // ---- 10) tr_dbg 短脉冲(< 阈值) 无事件 ----
        t_tr = 3'd5;
        wait_sd(80);            // 80 < TR_STUCK(200)
        t_tr = 3'd0;
        wait_sd(20);
        no_ev("tr-short-pulse");

        // ---- 11) tr_dbg 持续非 0 (> 阈值) -> TR_STUCK, 回 0 后再来一次 ----
        t_tr = 3'd3;
        wait_sd(400);           // 400 > TR_STUCK(200)
        get_ev(8'h20, 12'h001, "tr-stuck-1st");
        t_tr = 3'd0;
        wait_sd(40);
        no_ev("tr-cleared");
        t_tr = 3'd6;
        wait_sd(400);
        get_ev(8'h20, 12'h002, "tr-stuck-2nd");
        t_tr = 3'd0;
        wait_sd(40);

        // ---- 12) 事件在途时同码再次命中: 补发第二行, count 累加不失真 ----
        //      (第一行先不去 ack, 让采集侧保持 h_req, 期间再制造一次 skip 递增)
        t_skip = 4'd1;
        to = 0;
        while (ev_req !== 1'b1 && to < 100000) begin @(posedge clk); to = to + 1; end
        if (ev_req !== 1'b1) begin
            errors = errors + 1; $display("FAIL pending-burst: no first event");
        end else begin
            if (ev_code !== 8'h02 || ev_cnt !== 12'h003) begin
                errors = errors + 1;
                $display("FAIL pending-burst-1st: got code=%02x cnt=%03x expect 02/003", ev_code, ev_cnt);
            end else $display("OK   pending-burst-1st: EV CODE=02 CNT=003");
            t_skip = 4'd2;              // 在途期间再命中一次
            wait_sd(30);
            ev_ack = 1'b1; @(posedge clk); ev_ack = 1'b0;
            @(posedge clk); @(posedge clk);
            // 补发的第二行: 同码, count 已累加
            get_ev(8'h02, 12'h004, "pending-burst-2nd");
        end

        // ---- 13) 正常业务序列零误报 ----
        t_state = 4'd1;  t_skip = 4'd0; t_dbg = 5'd7; t_tr = 3'd0; t_wavd = 1'b1;
        wait_sd(40);
        no_ev("normal-seq-final");
        // 正常切换: 1->2->3->4->1 + 短暂 tr 活动 + wav 保持 1
        t_state = 4'd2; wait_sd(10); t_state = 4'd3; wait_sd(10);
        t_tr = 3'd1;    wait_sd(20); t_tr = 3'd0;    wait_sd(10);
        t_state = 4'd4; wait_sd(10); t_state = 4'd1; wait_sd(10);
        no_ev("normal-load-cycle");

        // ---- 14) [43-S1] cfg_oor 上升沿 -> 0x51 CFG_PRD(每越界一次一发, 计数累加) ----
        t_oor = 1'b1;
        get_ev(8'h51, 12'h001, "prd-oor-1st");
        t_oor = 1'b0;
        wait_sd(40);
        no_ev("prd-oor-cleared");
        t_oor = 1'b1;
        get_ev(8'h51, 12'h002, "prd-oor-2nd");
        t_oor = 1'b0;
        wait_sd(40);

        // ---- 15) [48-S2] bmp_error 置码沿 -> 0x11 BMP_ERR_HDR(每次置码恰一发) ----
        t_berr = 3'd1;          // ERR_HEADER
        get_ev(8'h11, 12'h001, "hdr-1st");
        t_berr = 3'd0;          // 进 IDLE 自清
        wait_sd(20);
        no_ev("hdr-cleared");
        t_berr = 3'd1;          // 同一张图重试再败 -> 第二发
        get_ev(8'h11, 12'h002, "hdr-2nd");
        t_berr = 3'd0;
        wait_sd(20);
        t_berr = 3'd2;          // ERR_TRUNCATED: 不占 0x11 槽(经 02 BMP_SKIP 体现)
        wait_sd(20);
        no_ev("berr-truncated-no-slot");
        t_berr = 3'd3;          // ERR_TIMEOUT: 同上
        wait_sd(20);
        no_ev("berr-timeout-no-slot");
        t_berr = 3'd0;
        wait_sd(20);

        // ---- 16) [48-S2] bmp_trunc 脉冲 -> 0x04 BMP_TRUNC(计数累加) ----
        t_trunc = 1'b1; wait_sd(2); t_trunc = 1'b0;
        get_ev(8'h04, 12'h001, "trunc-1st");
        wait_sd(20);
        no_ev("trunc-no-repeat");   // 1 拍脉冲只记一发(取沿防重复)
        t_trunc = 1'b1; wait_sd(2); t_trunc = 1'b0;
        get_ev(8'h04, 12'h002, "trunc-2nd");
        wait_sd(20);

        if (errors == 0) $display("TEST_PASS tb_error_collect all_checks");
        else             $display("TEST_FAIL tb_error_collect errors=%0d", errors);
        $finish;
    end
endmodule
