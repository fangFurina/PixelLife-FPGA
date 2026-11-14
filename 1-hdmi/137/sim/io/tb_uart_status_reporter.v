`timescale 1ns/1ps
/*********************************************************************
 * tb_uart_status_reporter.v -- D02 S1 + D03 S1 + 43-S1 第一关: 组帧/字段/节流/门控 TB
 *   用例: 开机横幅 / 状态行逐字节 / 采集量变化跟随 / UART_EN=0 静默
 *         [D03] 事件行逐字节 / 事件不占状态行号 / 事件不打断状态行 /
 *               事件在途(电平保持)不会重复发 / SRC 字段派生 + 定宽补空
 *         [43-S1] 横幅 43 口径(前缀 + BIT_ID 含步号) /
*         [51-D2] 2026-09-16: BIT_ID 51F2_0001, 横幅 '51_f2_01 boot, bit=51F20001'（诊断件: PRD= 报"数到的毫秒数"）。
 *         [51-S4] 2026-09-16: BIT_ID 5154_0001, 横幅 '51_s4_01 boot, bit=51540001'（约束卫生订正; RTL 只动身份）。
 *                 状态行尾部 PRD= 跟随周期变化(3000/5000/500/30000)
 *   接收侧为独立闭式模型; sd_clk 与 clk 同频异相(7ns)以走真实 CDC 路径。
 *   事件侧模型 = 假采集器: 置 ev_req 电平, 收到 ev_ack 才撤(与 error_collect 同款握手)。
 *
 * 43-S1 修订记录(2026-09-12):
 *   ① 【先修 TB 再改 RTL】42-S3c 把横幅前缀改成 42_s3c_1 并期望 bit=42000003,
 *      但本 TB 的 DUT 例化仍是 BIT_ID=32'h3600_0001 ⇒ **该 TB 自 42-S3c 起一直 FAIL**
 *      (实测 banner pos 19/20/26 三处失配)。根因不是 RTL, 是 TB 与 RTL 脱钩 —— 且
 *      该 TB 当时未被纳入回归脚本, 所以"回归 0 FAIL"从未覆盖到它。
 *      43-S1 一并处置: 期望与例化都改到 43 口径, 并把本 TB 纳入 run_baseline14。
 *   ② BIT_ID 例化值 = 32'h4301_0001(43 工程 · 步 01 · 构建 01), 横幅 '43_s1_01'。
 *   ③ 状态行尾部 +" PRD=03000"(10B, 72B -> 82B); PRD = 轮播周期 ms 的 5 位十进制
 *      (零填充), 由 uart_status_reporter 内部 double-dabble 生成。
 *      注: 顶层把请求值钳到 500..30000ms 后才进 reporter(见 top.v pms_eff),
 *      本 TB 直连 reporter, 故只测"给定值 -> 正确 BCD"这一段(钳位由 tb_period_cfg 覆盖)。
 *
 * 45-S2 修订(2026-09-12): BIT_ID 例化值 4301_0001 -> **4502_0001**(45 工程 · 步 02 ·
 *   构建 01), 横幅期望 '43_s1_01 boot, bit=43010001' -> **'45_s2_01 boot, bit=45020001'**。
 *   (43 的教训: 改身份常量必须 RTL 例化值 / TB 例化值 / TB 期望三处同一提交内同步。)
 * 45-S2b 修订(2026-09-13): 构建序号 0001 -> **0002**(沿消费修正件), 横幅 '45_s2_02'
 *   boot, bit=45020002; 三处同步同上。
 * 45-S3 修订(2026-09-13): BIT_ID **4503_0001**(45 工程 · 步 03 · 构建 01), 横幅
 *   '45_s3_01 boot, bit=45030001'; 三处同步同上。
 * 46-S3 修订(2026-09-13): BIT_ID **4603_0001**, 横幅 '46_s3_01 boot, bit=46030001';
 * 48-S1 修订(2026-09-15): BIT_ID **4801_0001**, 横幅 '48_s1_01 boot, bit=48010001'。
 * 51-D2 修订(2026-09-16): BIT_ID **51F2_0001**(诊断件 D2 · PRD= 报 ms_peak), 横幅
 *   '51_f2_01 boot, bit=51F20001'; 两处例化值 + 横幅期望同步(纪律: 改"界面"连带
 * 51-S4 修订(2026-09-16): BIT_ID **5154_0001**, 横幅 '51_s4_01 boot, bit=51540001';
 *   同上三处同步(两处例化 + 横幅期望)。
 *   其专用 TB 同步改, 43-S1 的教训不再重演)。
 *   状态行尾部追加 " AU=x U=xxxx"(12B, 82B -> 94B; 43 纪律只追加不重排),
 *   新增用例 10 验证 AU/U 跟随输入(出声/滞回停样/欠载计数值)。
 * 54-A6-S1: 状态行尾部再追加 " MNT=1/00/08/G0"(15B, 94B -> 109B; 同一只追加
 *   不重排纪律); 新输入 t_mok/t_merr/t_tcnt/t_gua 恒定驱动, 全部状态行期望
 *   同步补尾。BIT_ID 5601_0001(横幅 56_h1_01, 56-H1 首件)。
 * 60-IR-S1 修订(2026-09-20): BIT_ID **60A1_0001**, 横幅 '60_i1_01 boot,
 *   bit=60A10001'(三处同步: 两处例化 + 横幅期望); DUT 新增 ev_src 输入
 *   (1=IR 载荷槽)并新增用例 6b: ev_src=1 时 SRC=IR(CODE=红外命令码,
 *   与错误码 0x02/0x10/0x30 撞名也可区分)。
 *********************************************************************/
module tb_uart_status_reporter;
    localparam integer CLK_HZ   = 50_000_000;
    localparam integer BAUD     = 115_200;
    localparam integer BIT_NS   = (CLK_HZ/BAUD) * 20;   // 8680 ns
    localparam integer RPT_CLKS = 2_000_000;            // 40ms (仿真加速, 实际 10M=200ms)
                                                        // 保持"状态行 6.25ms << 周期"的真实比例,
                                                        // 避免压缩周期下 tick 与事件行争用失真
    localparam integer BOOT_CLKS= 20_000;               // 0.4ms

    reg clk    = 1'b0;
    reg sd_clk = 1'b0;
    reg rst_n  = 1'b0;

    always #10 clk = ~clk;
    initial begin sd_clk = 1'b0; #7; forever #10 sd_clk = ~sd_clk; end

    // ---- 被观测的准静态量(全部固定, 除 idx/busy/br/prd 在运行中改) ----
    reg [3:0] t_state = 4'd1;
    reg [3:0] t_idx   = 4'd2;
    reg [3:0] t_cnt   = 4'd5;
    reg       t_busy  = 1'b0;
    reg       t_auto  = 1'b1;
    reg [2:0] t_wav   = 3'd3;
    reg [4:0] t_dbg   = 5'd7;
    reg [3:0] t_skip  = 4'd0;
    // 54-A6-S1: fss 观测输入(恒定驱动; 期望尾 " MNT=1/00/08/G0")
    reg       t_mok   = 1'b1;
    reg [7:0] t_merr  = 8'd0;
    reg [4:0] t_tcnt  = 5'd8;
    reg       t_gua   = 1'b0;
    reg [4:0] t_br    = 5'd5;
    reg [3:0] t_ct    = 4'd5;
    reg       t_reg   = 1'b0;
    reg       t_leg   = 1'b0;
    reg [15:0] t_prd  = 16'd3000;   // 43-S1: 轮播周期(ms), 复位默认 3000
    reg [1:0]  t_au   = 2'd0;       // 46-S2: {started, wav_active}
    reg [15:0] t_ur   = 16'd0;      // 46-S2: underrun_cnt

    // ---- 事件侧: 假采集器(电平 + 收到 ack 才撤) ----
    reg        ev_req_r = 1'b0;
    reg [7:0]  ev_code_r = 8'h00;
    reg [11:0] ev_cnt_r  = 12'h000;
    reg        ev_src_r  = 1'b0;   // 60-IR-S1: 1=IR 载荷槽(默认 0 = 错误槽, 既有期望不变)
    wire       ev_ack_w;
    wire       ev_req_drv = ev_req_r & ~ev_ack_w;   // 与 error_collect 同款: ack 同拍落低

    always @(posedge clk) if (ev_ack_w) ev_req_r <= 1'b0;

    wire       tick, tx, busy, done;
    wire       tx_start;
    wire [7:0] tx_data;
    wire       tx_start_off;

    integer   errors = 0;
    integer   cap_n;
    integer   k;
    reg [7:0] cap [0:127];
    reg [7:0] rxb;
    reg [7:0] e;

    baud_tick #(.CLK_FREQ_HZ(CLK_HZ), .BAUD_RATE(BAUD)) u_bt (
        .clk(clk), .rst_n(rst_n), .tick(tick));

    uart_tx u_tx (
        .clk(clk), .rst_n(rst_n), .tick(tick),
        .start(tx_start), .data(tx_data), .tx(tx), .busy(busy), .done(done));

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
        .ev_req(ev_req_drv), .ev_code(ev_code_r), .ev_cnt(ev_cnt_r), .ev_src(ev_src_r), .ev_ack(ev_ack_w)
    );

    uart_status_reporter #(
        .REPORT_CLKS(RPT_CLKS), .BOOT_CLKS(BOOT_CLKS),
        .BIT_ID(32'h62A2_0001), .UART_EN(1'b0)
    ) u_rpt_off (
        .clk(clk), .rst_n(rst_n),
        .tx_busy(busy), .tx_done(done), .tx_start(tx_start_off), .tx_data(),
        .sd_clk(sd_clk),
        .sd_state_code(t_state), .sd_image_index(t_idx), .sd_image_count(t_cnt),
        .sd_busy(t_busy), .sd_auto_mode(t_auto), .sd_wav_count(t_wav),
        .sd_dbg_state(t_dbg), .sd_dbg_skip(t_skip),
        .sd_mnt_ok(t_mok), .sd_mnt_err(t_merr), .sd_tbl_count(t_tcnt), .sd_scan_guard(t_gua),
        .bright_lvl(t_br), .contrast_lvl(t_ct),
        .disp_region(t_reg), .legacy_mode(t_leg),
        .period_ms(t_prd),
        .aud_obs(t_au), .aud_underrun(t_ur),
        .ev_req(1'b0), .ev_code(8'h00), .ev_cnt(12'h000), .ev_src(1'b0), .ev_ack()
    );

    // 收一个字节(假定已在起始位下降沿之后调用)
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

    // 收集一行余下字节(首字节已收进 rxb)
    task cap_body;
        integer guard;
        begin
            cap_n = 0;
            guard = 0;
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

    // 等下一行并整行收下
    task capture_line;
        begin
            rx_byte;
            cap_body;
        end
    endtask

    // 收下"当前正在发送"的这一行(调用点已站在其起始位)
    task capture_line_cur;
        begin
            rx_body;
            cap_body;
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
            if (errors == err0) begin
                $display("OK   %0s  (t=%0t ns)", tag, $time);
            end else begin
                $write("     got (t=%0t): ", $time);
                for (k = 0; k < cap_n; k = k + 1) $write("%c", cap[k]);
                $write("\n");
            end
        end
    endtask

    task raise_ev;
        input [7:0]  c;
        input [11:0] n;
        begin
            ev_code_r = c;
            ev_cnt_r  = n;
            ev_req_r  = 1'b1;
        end
    endtask

    // 43-S1: 改周期 -> 等 double-dabble 结算 + 一个报告节拍 -> 收下一行状态行
    task check_prd;
        input [15:0]     new_ms;
        input [8*128-1:0] exp;   // 54-A6-S1: 状态行 107B > 96, 放宽到 128
        input integer    elen;
        input [255:0]    tag;
        begin
            t_prd = new_ms;
            #2000;                  // 远超 double-dabble 的 16 拍
            capture_line;
            check_line(exp, elen, tag);
        end
    endtask

    initial begin
        $display("=== tb_uart_status_reporter start (D02 S1 + D03 S1 + 43-S1) ===");
        rst_n = 1'b0;
        #500;
        rst_n = 1'b1;

        // ---- 1) 开机横幅(29B, 62-A2 起前缀 62_a2_01 / BIT_ID 62A2_0001) ----
        capture_line;
        check_line("62_a2_01 boot, bit=62A20001", 27, "banner");

        // ---- 2) 状态行 1 ----
        capture_line;
        check_line("N=000001 ST=1 IMG=2/5 AUTO=1 BUSY=0 WAV=3 BC=05/05 REG=0 LG=0 DBG=07/0 PRD=03000 AU=0 U=0000 MNT=1/00/08/G0", 107, "line1");

        // ---- 3) 采集量改变(sd 域), 下一拍快照 tick 才跟随 ----
        t_idx  = 4'd3;
        t_busy = 1'b1;
        t_br   = 5'd20;
        #2000;

        // ---- 4) 事件行: 空闲即发, 不占用状态行号 ----
        //      快照仍为上一拍 tick 采到的值(IMG=2/5) -> 事件行与相邻状态行同快照
        raise_ev(8'h02, 12'h003);
        capture_line;
        check_line("EV NT=000001 CODE=02 SRC=BMP CNT=003 ST=1 IMG=2/5", 49, "event-bmp");

        // ---- 5) 事件行跨过状态行节拍: 状态行被推迟但不丢(stat_pend) ----
        //      在节拍前 ~0.5ms 抛事件 -> 事件行(4.4ms)跨过节拍, 状态行紧接其后且 N 连号
        //      (分层探测 tick_cnt 自定时刻, 不依赖绝对延时)
        wait (u_rpt.full_diag.tick_cnt == 24'd1_975_000);
        raise_ev(8'h10, 12'h012);
        capture_line;
        check_line("EV NT=000001 CODE=10 SRC=SD  CNT=012 ST=1 IMG=2/5", 49, "event-sd-pad");
        capture_line;
        check_line("N=000002 ST=1 IMG=3/5 AUTO=1 BUSY=1 WAV=3 BC=20/05 REG=0 LG=0 DBG=07/0 PRD=03000 AU=0 U=0000 MNT=1/00/08/G0", 107, "line2-deferred-not-lost");

        // ---- 6) 事件在状态行发送中途到达: 状态行不被打断, 事件发在其后 ----
        @(negedge tx);              // 站在状态行 3 的起始位上
        raise_ev(8'h30, 12'h002);
        capture_line_cur;           // 把正在发送的状态行 3 整行收下
        check_line("N=000003 ST=1 IMG=3/5 AUTO=1 BUSY=1 WAV=3 BC=20/05 REG=0 LG=0 DBG=07/0 PRD=03000 AU=0 U=0000 MNT=1/00/08/G0", 107, "line3-not-interrupted");
        capture_line;
        check_line("EV NT=000003 CODE=30 SRC=WAV CNT=002 ST=1 IMG=3/5", 49, "event-after-line3");
        capture_line;
        check_line("N=000004 ST=1 IMG=3/5 AUTO=1 BUSY=1 WAV=3 BC=20/05 REG=0 LG=0 DBG=07/0 PRD=03000 AU=0 U=0000 MNT=1/00/08/G0", 107, "line4-no-loss");

        // ---- 6b) 60-IR-S1: ev_src=1 -> SRC=IR(CODE=红外命令码; 0x62 与错误码无撞名,
        //      但同用例口径覆盖 0x02/0x10/0x30 撞名族的渲染逻辑分支) ----
        ev_src_r = 1'b1;
        raise_ev(8'h62, 12'h001);
        capture_line;
        check_line("EV NT=000004 CODE=62 SRC=IR  CNT=001 ST=1 IMG=3/5", 49, "event-ir-src");
        ev_src_r = 1'b0;

        // ---- 7) 门控: UART_EN=0 静默 ----
        if (tx_start_off !== 1'b0) begin
            errors = errors + 1;
            $display("FAIL UART_EN=0 tx_start != 0");
        end else begin
            $display("OK   UART_EN=0 silent");
        end

        // ---- 8) [43-S1] PRD= 跟随周期: 3000 默认已验(step2), 再验三个边界值 ----
        //      5000 = 常规改动; 500 = 下限(验前导零); 30000 = 上限(验最高位 3)
        check_prd(16'd5000,  "N=000005 ST=1 IMG=3/5 AUTO=1 BUSY=1 WAV=3 BC=20/05 REG=0 LG=0 DBG=07/0 PRD=05000 AU=0 U=0000 MNT=1/00/08/G0", 107, "prd-5000");
        check_prd(16'd500,   "N=000006 ST=1 IMG=3/5 AUTO=1 BUSY=1 WAV=3 BC=20/05 REG=0 LG=0 DBG=07/0 PRD=00500 AU=0 U=0000 MNT=1/00/08/G0", 107, "prd-500-leading-zero");
        check_prd(16'd30000, "N=000007 ST=1 IMG=3/5 AUTO=1 BUSY=1 WAV=3 BC=20/05 REG=0 LG=0 DBG=07/0 PRD=30000 AU=0 U=0000 MNT=1/00/08/G0", 107, "prd-30000-max");

        // ---- 9) [43-S1] 同值不重算: 再发一行, PRD 保持且 N 继续连号 ----
        capture_line;
        check_line("N=000008 ST=1 IMG=3/5 AUTO=1 BUSY=1 WAV=3 BC=20/05 REG=0 LG=0 DBG=07/0 PRD=30000 AU=0 U=0000 MNT=1/00/08/G0", 107, "prd-hold-no-rebuild");

        // ---- 10) [46-S2] AU=/U= 跟随输入: 出声 -> 滞回停样(AU=2) -> 欠载计数 hex ----
        t_au = 2'b11; t_ur = 16'h00ff;
        #2000;
        capture_line;
        check_line("N=000009 ST=1 IMG=3/5 AUTO=1 BUSY=1 WAV=3 BC=20/05 REG=0 LG=0 DBG=07/0 PRD=30000 AU=1 U=00FF MNT=1/00/08/G0", 107, "au-playing-hex");

        t_au = 2'b10;                 // started && !wav_active = 滞回停样
        #2000;
        capture_line;
        check_line("N=000010 ST=1 IMG=3/5 AUTO=1 BUSY=1 WAV=3 BC=20/05 REG=0 LG=0 DBG=07/0 PRD=30000 AU=2 U=00FF MNT=1/00/08/G0", 107, "au-stalled");

        if (errors == 0) $display("TEST_PASS tb_uart_status_reporter all_checks");
        else             $display("TEST_FAIL tb_uart_status_reporter errors=%0d", errors);
        $finish;
    end
endmodule
