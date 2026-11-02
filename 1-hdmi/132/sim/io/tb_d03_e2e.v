`timescale 1ns/1ps
/*********************************************************************
 * tb_d03_e2e.v -- D03 S1 第一关(联调): 采集器 + 上报器 + uart_tx 全链
 *   与 top.v 同款接线(不含 SD 卡/BMP 通路), 验证:
 *     (1) 开机: 横幅 -> 自检事件行 CODE=00 SRC=SEL -> 状态行 N=000001
 *     (2) 错误注入(脚本侧直接喂状态口): 0A / 10 / 02 三个码各出行一次,
 *         事件行的 NT 取最近状态行号、ST/IMG 取该行同一快照
 *     (3) 事件行不占状态行号: 后续状态行 N 连号(000002/000003/000004)
 *     (4) 事件行的 ev_ack 真回采集器: 采集器不重复上报(每码只一行)
 *
 * 48-S1(2026-09-15) 同步: 横幅/BIT_ID 48 口径 + error_collect 两新口(sd_bmp_trunc/
 *   sd_bmp_error)接静态零并新增 11/04 两注入用例; 补接 46-S2 的 aud_obs/aud_underrun
 *   (此前悬空, 状态行 U= 字段渲染 X), 状态行期望 80B -> 92B(46-S2 口径)。
 * 60-IR-S1(2026-09-20) 同步: 横幅/BIT_ID 60_i1_01/60A1_0001 + error_collect IR
 *   载荷槽两口(ir_key_ev/ir_key_cmd) + ev_src 全链接通, 新增用例 7(两键命令码
 *   事件 CODE=62/C2 SRC=IR, CNT 累加, 状态行号连续)。
 * 43-S1(2026-09-12) 同步: 上报器横幅/BIT_ID 改 43 口径、状态行尾部 +" PRD=03000"
 *   (72B -> 82B), 新增 period_ms 端口。本 TB 与 tb_uart_status_reporter 同属
 *   "43-S1 口径变更"的爆炸半径 —— 两个 TB 都是因为它们没被纳入回归才长期带病。
 *********************************************************************/
module tb_d03_e2e;
    localparam integer CLK_HZ   = 50_000_000;
    localparam integer BAUD     = 115_200;
    localparam integer BIT_NS   = (CLK_HZ/BAUD) * 20;   // 8680 ns
    localparam integer RPT_CLKS = 2_000_000;            // 40ms (仿真加速, 实际 200ms)
    localparam integer BOOT_CLKS= 5_000;                // 100us (与 SELF_CLKS 拉开 -> 横幅在前)
    localparam integer SELF_CLKS= 7_000;                // 140us (实际 150ms)

    reg clk    = 1'b0;
    reg sd_clk = 1'b0;
    reg rst_n  = 1'b0;

    always #10 clk = ~clk;
    initial begin sd_clk = 1'b0; #7; forever #10 sd_clk = ~sd_clk; end

    // ---- sd 域只读量(本 TB 直接喂 = 故障/正常序列注入点) ----
    reg [3:0] t_state = 4'd1;
    reg [3:0] t_idx   = 4'd2;
    reg [3:0] t_cnt   = 4'd5;
    reg       t_busy  = 1'b0;
    reg       t_auto  = 1'b1;
    reg [2:0] t_wav   = 3'd3;
    reg [4:0] t_dbg   = 5'd7;
    // 54-A6-S1: fss 观测输入(恒定驱动; 期望尾 " MNT=1/00/08/G0")
    reg       t_mok  = 1'b1;
    reg [7:0] t_merr = 8'd0;
    reg [4:0] t_tcnt = 5'd8;
    reg       t_gua  = 1'b0;
    reg [3:0] t_skip  = 4'd0;
    reg [2:0] t_tr    = 3'd0;
    reg       t_wavd  = 1'b0;
    reg [3:0] t_br    = 4'd5;
    reg [3:0] t_ct    = 4'd5;
    reg       t_reg   = 1'b0;
    reg       t_leg   = 1'b0;
    reg [15:0] t_prd  = 16'd3000;   // 43-S1: 轮播周期(ms)
    reg        t_oor  = 1'b0;       // 43-S1 修复: error_collect.cfg_oor 此前悬空(=z->X)使 ev_code 全变 X
    reg        t_trunc = 1'b0;     // 48-S2: bmp_trunc 脉冲(0x04 槽)
    reg [2:0]  t_berr  = 3'd0;     // 48-S2: bmp_error 码(0x11 槽)
    // 60-IR-S1: 红外标定通道注入(假解码器: 8 拍脉冲 + 保持型命令码)
    reg        t_ir_ev  = 1'b0;
    reg [7:0]  t_ir_cmd = 8'd0;
    // 60-i1-b3: 原始电平(clk 域), 恒高=无活动; 第 8 节驱动波形测捕获引擎
    reg        t_ir_lvl = 1'b1;
    // 46-S2: aud_obs/aud_underrun 端口此前漏接(悬空 z -> U= 字段渲染 X, 行宽 88)。
    // 本 TB 不测音频, 接静止零值即可(与 tb_uart_status_reporter 的 AU=0 U=0000 同款)。
    reg  [15:0] t_au = 16'd0;
    reg  [15:0] t_ur = 16'd0;

    // ---- UART 链 ----
    wire       tick, tx, busy, done;
    wire       tx_start;
    wire [7:0] tx_data;

    // ---- 采集器接口 ----
    wire       ev_req;
    wire [7:0] ev_code;
    wire [11:0] ev_cnt;
    wire       ev_src;              // 60-IR-S1: 1=IR 载荷槽
    wire       ev_ack;

    integer   errors = 0;
    integer   cap_n;
    integer   k, m;
    reg [7:0] cap [0:127];
    reg [7:0] rxb;
    reg [7:0] e;

    baud_tick #(.CLK_FREQ_HZ(CLK_HZ), .BAUD_RATE(BAUD)) u_bt (
        .clk(clk), .rst_n(rst_n), .tick(tick));

    uart_tx u_tx (
        .clk(clk), .rst_n(rst_n), .tick(tick),
        .start(tx_start), .data(tx_data), .tx(tx), .busy(busy), .done(done));

    error_collect #(
        .SELF_CLKS(SELF_CLKS), .TR_STUCK_CLKS(500_000_000), .EV_EN(1'b1)
    ) u_ec (
        .clk(clk), .rst_n(rst_n), .sd_clk(sd_clk),
        .sd_state_code(t_state), .sd_dbg_state(t_dbg), .sd_dbg_skip(t_skip),
        .sd_wav_scan_done(t_wavd), .sd_tr_dbg(t_tr),
        .cfg_oor(t_oor),
        .sd_bmp_trunc(t_trunc), .sd_bmp_error(t_berr),
        .ir_key_ev(t_ir_ev), .ir_key_cmd(t_ir_cmd),   // 60-IR-S1
        .ir_lvl(t_ir_lvl),                                // 60-i1-b3: 第 8 节驱动捕获波形
        .ev_req(ev_req), .ev_code(ev_code), .ev_cnt(ev_cnt),
        .ev_src(ev_src), .ev_ack(ev_ack)
    );

    uart_status_reporter #(
        .REPORT_CLKS(RPT_CLKS), .BOOT_CLKS(BOOT_CLKS),
        .BIT_ID(32'h62A2_0001), .UART_EN(1'b1)
    ) u_rpt (
        .clk(clk), .rst_n(rst_n),
        .tx_busy(busy), .tx_done(done), .tx_start(tx_start), .tx_data(tx_data),
        .sd_clk(sd_clk),
        .sd_state_code(t_state), .sd_image_index(t_idx), .sd_image_count(t_cnt),
        .sd_busy(t_busy), .sd_auto_mode(t_auto), .sd_wav_count(t_wav),
        .sd_dbg_state(t_dbg), .sd_dbg_skip(t_skip),
        .sd_mnt_ok(t_mok), .sd_mnt_err(t_merr), .sd_tbl_count(t_tcnt), .sd_scan_guard(t_gua),
        .bright_lvl(t_br), .contrast_lvl(t_ct),
        .disp_region(t_reg), .legacy_mode(t_leg),
        .period_ms(t_prd),
        .aud_obs(t_au), .aud_underrun(t_ur),
        .ev_req(ev_req), .ev_code(ev_code), .ev_cnt(ev_cnt), .ev_src(ev_src), .ev_ack(ev_ack)
    );

    task rx_body;
        begin
            #(BIT_NS/2);
            if (tx !== 1'b0) begin errors = errors + 1; $display("FAIL start bit"); end
            for (k = 0; k < 8; k = k + 1) begin
                #(BIT_NS);
                rxb[k] = tx;
            end
            #(BIT_NS);
            if (tx !== 1'b1) begin errors = errors + 1; $display("FAIL stop bit"); end
        end
    endtask

    task rx_byte;
        begin
            @(negedge tx);
            rx_body;
        end
    endtask

    task capture_line;
        integer guard;
        begin
            cap_n = 0;
            guard = 0;
            rx_byte;
            while (rxb !== 8'h0A && guard < 200) begin
                if (rxb != 8'h0D) begin
                    cap[cap_n] = rxb;
                    cap_n      = cap_n + 1;
                end
                rx_byte;
                guard = guard + 1;
            end
        end
    endtask

    task check_line;
        input [8*128-1:0] exp;   // 54-A6-S1: 状态行 107B > 96, 放宽到 128
        input integer    elen;
        input [255:0]    tag;
        integer err0;
        begin
            err0 = errors;
            if (cap_n != elen) begin
                errors = errors + 1;
                $display("FAIL %0s length got=%0d exp=%0d", tag, cap_n, elen);
            end
            for (k = 0; k < elen; k = k + 1) begin
                e = exp[8*(elen-1-k) +: 8];
                if (cap[k] !== e) begin
                    errors = errors + 1;
                    $display("FAIL %0s pos %0d got=%c exp=%c", tag, k, cap[k], e);
                end
            end
            if (errors == err0) $display("OK   %0s  (t=%0t ns)", tag, $time);
            else begin
                $write("     got (t=%0t): ", $time);
                for (k = 0; k < cap_n; k = k + 1) $write("%c", cap[k]);
                $write("\n");
            end
        end
    endtask

    // 60-i1-b3: 简易断言助手(本 TB 原只有整行比对, 捕获行 NT 随状态行漂移故逐字段查)
    task chk;
        input cond;
        input [255:0] tag;
        begin
            if (cond !== 1'b1) begin
                errors = errors + 1;
                $display("FAIL %0s (t=%0t)", tag, $time);
            end
        end
    endtask

    // ---- 60-i1-b3 助手: 半字节转 ASCII 与"等到下一行事件行"(跳过状态行) ----
    function [7:0] hx4;
        input [3:0] v;
        begin hx4 = (v < 4'd10) ? (8'h30 + {4'd0, v}) : (8'h37 + {4'd0, v}); end
    endfunction

    function [3:0] ah4;   // ASCII -> 半字节(与 hx4 互逆, 供回读 CODE 字段做数值比较)
        input [7:0] c;
        begin
            if (c >= "A") ah4 = c - 8'h37;
            else          ah4 = c - 8'h30;
        end
    endfunction

    reg       found;
    reg [7:0] exp8v, got8v;
    integer   ki;          // 60-i1-b3 专用循环变量(k 会被 capture_line/rx_body 内部复用清写)
    task wait_ev_line;
        integer guard;
        begin
            found = 1'b0;
            guard = 0;
            while (guard < 40) begin
                capture_line;
                if ((cap[0] === "E") && (cap[1] === "V")) begin found = 1'b1; guard = 40; end
                else guard = guard + 1;
            end
        end
    endtask

    initial begin
        $display("=== tb_d03_e2e start (collector + reporter + uart_tx) ===");
        rst_n = 1'b0;
        #500;
        rst_n = 1'b1;

        // ---- 1) 开机: 横幅 -> 自检事件行 -> 第一条状态行 ----
        capture_line;
        check_line("62_a2_01 boot, bit=62A20001", 27, "boot-banner");
        capture_line;
        check_line("EV NT=000000 CODE=00 SRC=SEL CNT=000 ST=0 IMG=0/0", 49, "boot-self-test");
        capture_line;
        check_line("N=000001 ST=1 IMG=2/5 AUTO=1 BUSY=0 WAV=3 BC=05/05 REG=0 LG=0 DBG=07/0 PRD=03000 AU=0 U=0000 MNT=1/00/08/G0", 107, "status-1");

        // ---- 2) 注入 0A(分区/BPB 失败): 事件行 + 紧随的状态行显示 ST=a ----
        t_state = 4'hA;
        capture_line;
        check_line("EV NT=000001 CODE=0A SRC=BMP CNT=001 ST=1 IMG=2/5", 49, "ev-0A-erra");
        capture_line;
        check_line("N=000002 ST=A IMG=2/5 AUTO=1 BUSY=0 WAV=3 BC=05/05 REG=0 LG=0 DBG=07/0 PRD=03000 AU=0 U=0000 MNT=1/00/08/G0", 107, "status-2");

        // ---- 3) 注入 10(SD 重初始化): a -> 1 无事件, 1 -> 0 出事件 ----
        t_state = 4'd1;
        #5000;
        t_state = 4'd0;
        capture_line;
        check_line("EV NT=000002 CODE=10 SRC=SD  CNT=001 ST=A IMG=2/5", 49, "ev-10-reinit");
        capture_line;
        check_line("N=000003 ST=0 IMG=2/5 AUTO=1 BUSY=0 WAV=3 BC=05/05 REG=0 LG=0 DBG=07/0 PRD=03000 AU=0 U=0000 MNT=1/00/08/G0", 107, "status-3");

        // ---- 4) 注入 02(坏图跳过): skip 0 -> 1 ----
        t_skip = 4'd1;
        capture_line;
        check_line("EV NT=000003 CODE=02 SRC=BMP CNT=001 ST=0 IMG=2/5", 49, "ev-02-skip");

        // ---- 5) 静默: 下一条必须是状态行(证明事件不重复上报 / 无非预期事件) ----
        capture_line;
        check_line("N=000004 ST=0 IMG=2/5 AUTO=1 BUSY=0 WAV=3 BC=05/05 REG=0 LG=0 DBG=07/1 PRD=03000 AU=0 U=0000 MNT=1/00/08/G0", 107, "status-4-no-extra-event");
        capture_line;
        check_line("N=000005 ST=0 IMG=2/5 AUTO=1 BUSY=0 WAV=3 BC=05/05 REG=0 LG=0 DBG=07/1 PRD=03000 AU=0 U=0000 MNT=1/00/08/G0", 107, "status-5-quiet");

        // ---- 6) [48-S2] 注入 11(BMP 头坏 -> 恢复环)与 04(截断哨兵)各出行一次 ----
        t_berr = 3'd1;
        capture_line;
        check_line("EV NT=000005 CODE=11 SRC=BMP CNT=001 ST=0 IMG=2/5", 49, "ev-11-err-hdr");
        t_berr = 3'd0;
        #5000;
        t_trunc = 1'b1; #100; t_trunc = 1'b0;
        capture_line;
        check_line("EV NT=000005 CODE=04 SRC=BMP CNT=001 ST=0 IMG=2/5", 49, "ev-04-trunc");
        capture_line;
        check_line("N=000006 ST=0 IMG=2/5 AUTO=1 BUSY=0 WAV=3 BC=05/05 REG=0 LG=0 DBG=07/1 PRD=03000 AU=0 U=0000 MNT=1/00/08/G0", 107, "status-6-after-new-codes");

        // ---- 7) [60-IR-S1] 红外命令码事件: CODE=<命令码> SRC=IR, 计数累加 ----
        t_ir_cmd = 8'h62;                       // ▲ 键
        t_ir_ev = 1'b1; repeat(8) @(posedge clk); t_ir_ev = 1'b0;
        capture_line;
        check_line("EV NT=000006 CODE=62 SRC=IR  CNT=001 ST=0 IMG=2/5", 49, "ev-ir-62");
        t_ir_cmd = 8'hC2;                       // ▶ 键(与 0x02/0x10/0x30 撞名族无关, 验载荷槽通用性)
        t_ir_ev = 1'b1; repeat(8) @(posedge clk); t_ir_ev = 1'b0;
        capture_line;
        check_line("EV NT=000006 CODE=C2 SRC=IR  CNT=002 ST=0 IMG=2/5", 49, "ev-ir-c2-cnt2");
        capture_line;
        check_line("N=000007 ST=0 IMG=2/5 AUTO=1 BUSY=0 WAV=3 BC=05/05 REG=0 LG=0 DBG=07/1 PRD=03000 AU=0 U=0000 MNT=1/00/08/G0", 107, "status-7-line-num-continuous");

        // ---- 8) [60-i1-b3] 时序抓取: 9ms低+4.5ms高+560低+560高+560低+1690高+560低+空闲 ----
        //      期望 8 行 CODE = 5A 2D 05 05 05 10 05 FF(100us/单位; 尾空闲=FF 超时)
        //      (前面全程空闲>=150ms 引擎已 ARM; 捕获行与状态行在 UART 交错, 逐行跳过状态行)
        t_ir_lvl = 1'b0; #9_000_000;   // 区间0: 引导低 9ms
        t_ir_lvl = 1'b1; #4_500_000;   // 区间1: 引导高 4.5ms
        t_ir_lvl = 1'b0; #560_000;     // 区间2: 载波段 560us
        t_ir_lvl = 1'b1; #560_000;     // 区间3: 位0 空号 560us
        t_ir_lvl = 1'b0; #560_000;     // 区间4: 载波段
        t_ir_lvl = 1'b1; #1_690_000;   // 区间5: 位1 空号 1690us
        t_ir_lvl = 1'b0; #560_000;     // 区间6: 载波段
        t_ir_lvl = 1'b1;               // 区间7: 帧尾空闲 -> FF 超时收队
        for (ki = 0; ki < 8; ki = ki + 1) begin
            wait_ev_line;
            if (found === 1'b1) begin
                // 标称值(100us/单位); 检测沿 3 clk 时延 => 量化允许 ±1 拍(FF 超时档除外)
                exp8v = (ki == 0) ? 8'h5A : (ki == 1) ? 8'h2D : (ki == 5) ? 8'h10 :
                        (ki == 7) ? 8'hFF : 8'h05;
                if (cap_n != 49) begin
                    errors = errors + 1;
                    $display("FAIL b3-len idx=%0d got=%0d", ki, cap_n);
                end
                got8v = {ah4(cap[18]), ah4(cap[19])};
                if (!((got8v === exp8v) ||
                      ((exp8v != 8'hFF) && ((got8v === exp8v - 8'd1) || (got8v === exp8v + 8'd1))))) begin
                    errors = errors + 1;
                    $write("FAIL b3-code idx=%0d got=%c%c exp=%02h line=", ki, cap[18], cap[19], exp8v);
                    for (m = 0; m < cap_n; m = m + 1) $write("%c", cap[m]);
                    $write("
");
                end
            end else begin
                errors = errors + 1;
                $display("FAIL b3-missing-capture-line idx=%0d", ki);
            end
        end

        if (errors == 0) $display("TEST_PASS tb_d03_e2e all_checks");
        else             $display("TEST_FAIL tb_d03_e2e errors=%0d", errors);
        $finish;
    end
endmodule
