`timescale 1ns/1ps
/*********************************************************************
 * tb_media_player_control.v -- 54-A1 控制层单元 TB
 * 目标: "3s 轮播变 6s"家族(案例02 #6/#9 / 案例08 / 51-F1 / 51-F2)
 *       **首次获得单元级防线** —— 此前毫秒时基住在 sd_card_bmp 里,
 *       没有任何 TB 能单独驱动它。
 * 六向量(周期参数用 20ms 缩短仿真; 50000 拍/毫秒的换算比例与 3000ms 完全同构):
 *  T1 自动触发间隔**精确** = period_ms*50000 拍(1.000x, 出 2x 立即 FAIL)
 *     + ms_peak 口径 = 间隔毫秒数-1(板上 PRD=02999 的单元级对应)
 *  T2 手动模式: 无自动触发; KEY2 8 拍脉冲恰触发一次; 装载忙时按下暂存、
 *     释放后补发(45-S2b 沿消费 + manual_pending 语义)
 *  T3 门控暂停: aud_busy 占用 10ms -> ms_cnt 暂停、free_ms 照跑 ->
 *     触发推迟恰 10ms、ms_peak=29(占用期不计入轮播间隔, 讲义第三讲 §1.8)
 *  T4 模式翻转清计时: 手动->自动重开一轮, 恰满周期触发(无残留早触发)
 *  T5 恢复环(48-S1): 首败 reload(不 next)/再败立即 next/image_index 变化重置配额
 *  T6 D3 观测(52-D3): 触发后 ~1.3ms 无 busy -> fire_lost; busy 上升清旗+
 *     ur_cnt 计数; 图号变化 ur_cnt 清零
 * 注: 本 TB 不例化存储子系统 —— 这正是 A1 拆层的意义(时基不再需要 SD 卡才能测)。
 *********************************************************************/
module tb_media_player_control;
    reg clk = 0, rst = 1;
    always #10 clk = ~clk;      // 50 MHz(与 sd_card_clk 同频)

    reg         sw_mode = 0;            // 0=自动
    reg         key_next = 0;
    reg  [15:0] period_ms = 16'd20;     // 20ms 缩短仿真; 换算比例(50000 拍/ms)不变
    reg         reader_ready = 1;       // 存储侧空闲(busy=~reader_ready)
    reg         scan_busy = 0;
    reg         aud_busy = 0;
    reg         load_error = 0;
    reg  [3:0]  image_index = 4'd0;
    reg  [3:0]  dbg_skip_bmp = 4'd0;

    wire        next_req, reload_req, auto_mode;
    wire [3:0]  dbg_skip;
    wire [15:0] ms_peak_o;

    media_player_control dut(
        .clk(clk), .rst(rst),
        .sw_mode(sw_mode), .key_next(key_next), .period_ms(period_ms),
        .reader_ready(reader_ready), .scan_busy(scan_busy), .aud_busy(aud_busy),
        .load_error(load_error), .image_index(image_index), .dbg_skip_bmp(dbg_skip_bmp),
        .next_req(next_req), .reload_req(reload_req),
        .auto_mode(auto_mode), .dbg_skip(dbg_skip), .ms_peak_o(ms_peak_o)
    );

    // ---- 观测: 拍计数 + 单拍脉冲计数(negedge 采样, 每个单拍脉冲恰采到一次) ----
    integer cycles = 0;
    always @(posedge clk) cycles = cycles + 1;
    integer n_req = 0, n_reload = 0;
    integer t1 = -1, t2 = -1;               // 头两发触发(T1 量间隔)
    integer t_last_trig = -1;               // 最近一发触发(T4 量翻转后满周期)
    integer t_auto = -1;                    // 最近一次 auto_mode 上升沿
    reg auto_d = 0;
    always @(negedge clk) begin
        if (next_req) begin
            if (t1 < 0)      t1 = cycles;
            else if (t2 < 0) t2 = cycles;
            t_last_trig = cycles;
            n_req = n_req + 1;
        end
        if (reload_req) n_reload = n_reload + 1;
        if (auto_mode && !auto_d) t_auto = cycles;
        auto_d = auto_mode;
    end

    integer errors = 0;
    integer n_base = 0;
    integer wt = 0;
    task expect_eq;
        input integer got, exp;
        input [255:0] tag;
        begin
            if (got !== exp) begin
                errors = errors + 1;
                $display("FAIL %0s: got=%0d exp=%0d", tag, got, exp);
            end
        end
    endtask

    // KEY2 事件口: 8 拍高电平(与 key_input 拉宽后同宽; 消费侧为沿检测)
    task press_key2;
        begin
            @(negedge clk); key_next = 1'b1;
            repeat (7) @(negedge clk);
            @(negedge clk); key_next = 1'b0;
        end
    endtask

    // load_error 单拍脉冲(bmp_read.load_error 为 1 拍协议)
    task pulse_load_error;
        begin
            @(negedge clk); load_error = 1'b1;
            @(negedge clk); load_error = 1'b0;
        end
    endtask

    // busy 上升一次: reader_ready 拉低 3 拍再放(busy=~reader_ready)
    task busy_pulse;
        begin
            @(negedge clk); reader_ready = 1'b0;
            repeat (3) @(negedge clk);
            reader_ready = 1'b1;
            repeat (3) @(negedge clk);
        end
    endtask

    localparam integer MS_NS     = 1_000_000;   // 1ms @1ns timescale
    localparam integer CYC_PER_MS = 50_000;     // 50000 拍 = 1ms(51-F1 常量)

    initial begin
        rst = 1; repeat (6) @(posedge clk); rst = 0;

        // ==== T1: 自动触发间隔精确 20ms(1.000x) + ms_peak=间隔-1 ====
        // 复位值 auto_mode_r=1 -> 先等"占位手动"(首个时钟沿掉 0), 再等消抖跟随回 1,
        // 否则 wait 会在复位值上立即通过(实测踩坑)。改轮询等两发触发(消抖时长
        // 不做定长假设), 间隔断言用采样拍号, 精确到拍。
        wait (auto_mode === 1'b0);
        wait (auto_mode === 1'b1);              // 消抖跟随 -> 自动(~20ms)
        wt = 0;
        while (n_req < 2 && wt < 90) begin #(MS_NS); wt = wt + 1; end
        expect_eq(n_req, 2, "T1-two-auto-triggers");
        expect_eq(t2 - t1, 20 * CYC_PER_MS, "T1-exact-1x-interval");   // 2x 家族防线
        // 首发的 ms_peak 含复位->消抖的等待期(无断言价值); 二发起才是纯周期间隔
        expect_eq(ms_peak_o, 19, "T1-ms-peak-interval-minus-1");       // 板级 PRD=02999 对应

        // ==== T2: 手动模式 ====
        @(negedge clk); sw_mode = 1'b1;         // 拨手动
        #(30 * MS_NS);                          // 等消抖跟随(窗内可能再吃 1 发自动触发, 属正常)
        expect_eq(auto_mode, 1'b0, "T2-manual-mode");
        n_req = 0;
        #(30 * MS_NS);                          // 手动下 30ms 无自动触发
        expect_eq(n_req, 0, "T2-no-auto-in-manual");
        press_key2;                             // 空闲下按键 -> 恰触发一次
        repeat (20) @(negedge clk);
        expect_eq(n_req, 1, "T2-key-fires-once");
        reader_ready = 1'b0;                    // 装载忙(busy=1)
        press_key2;                             // 忙时按下 -> 暂存不触发
        #(10 * MS_NS);
        expect_eq(n_req, 1, "T2-pending-held-while-busy");
        reader_ready = 1'b1;                    // 释放 -> 补发
        repeat (20) @(negedge clk);
        expect_eq(n_req, 2, "T2-pending-fires-after-release");
        expect_eq(n_reload, 0, "T2-no-reload");

        // ==== T3: 门控暂停(占用期不计入轮播间隔) ====
        @(negedge clk); sw_mode = 1'b0;         // 拨回自动
        #(30 * MS_NS);                          // 等消抖(模式翻转清计时)
        wait (next_req === 1'b1);               // 对齐一次触发, 从这里开占用窗口
        @(negedge clk);
        #(8 * MS_NS);                           // 计数到 8ms 处
        aud_busy = 1'b1;                        // 音频占用总线 10ms: ms_cnt 暂停
        #(10 * MS_NS);
        aud_busy = 1'b0;
        #(25 * MS_NS);                          // 剩余 12ms + 余量 -> 触发
        expect_eq(n_req, 4, "T3-gated-trigger-fired");                  // #3=对齐的那发, #4=门控后这发
        expect_eq(ms_peak_o, 29, "T3-interval-30ms");                   // 20ms 计数 + 10ms 占用

        // ==== T4: 模式翻转清计时 ====
        @(negedge clk); sw_mode = 1'b1;         // 手动(消抖窗内可能再吃 1 发, 属正常)
        #(30 * MS_NS);
        expect_eq(auto_mode, 1'b0, "T4-manual-again");
        n_base = n_req;                         // 手动稳态基线(窗内是否多吃 1 发与消抖时序有关, 断言用相对值)
        @(negedge clk); sw_mode = 1'b0;         // 再拨回自动(翻转沿清计时)
        wait (auto_mode === 1'b1);              // 消抖跟随(约 20ms)
        #(8 * MS_NS);
        expect_eq(n_req - n_base, 0, "T4-no-early-fire");               // 残留计数应在翻转时清掉
        #(20 * MS_NS);                          // 满周期触发
        expect_eq(n_req - n_base, 1, "T4-fires-full-period");
        expect_eq(t_last_trig - t_auto, 20 * CYC_PER_MS, "T4-exact-period-after-reflip");

        // ==== T5: 恢复环(48-S1 三态) ====
        n_reload = 0; n_req = 0;
        pulse_load_error;                       // 首败 -> reload, 不 next
        repeat (4) @(negedge clk);
        expect_eq(n_reload, 1, "T5-first-error-reload");
        expect_eq(n_req, 0, "T5-first-error-no-skip");
        pulse_load_error;                       // 再败 -> 立即跳过
        repeat (4) @(negedge clk);
        expect_eq(n_reload, 1, "T5-second-error-no-more-reload");
        expect_eq(n_req, 1, "T5-second-error-skip");
        image_index = 4'd1;                     // 图号提交 -> 配额重置
        repeat (4) @(negedge clk);
        pulse_load_error;                       // 又按首败处理
        repeat (4) @(negedge clk);
        expect_eq(n_reload, 2, "T5-quota-reset-by-index");

        // ==== T6: D3 观测仪(52-D3) ====
        // T5 的 skip(next_req) 后 busy 一直没升 -> ~1.3ms 后 fire_lost
        #(2 * MS_NS);
        expect_eq(dbg_skip[3], 1'b1, "T6-fire-lost-set");
        busy_pulse;                             // busy 上升: 清旗 + ur_cnt=1
        busy_pulse;                             // 再一次: ur_cnt=2
        repeat (4) @(negedge clk);
        expect_eq(dbg_skip[3], 1'b0, "T6-fire-lost-cleared");
        // ur_cnt 只在 fire_lost=1 时经 dbg_skip 透出({1,ur_cnt}); 清旗后直读内部计数
        expect_eq(dut.ur_cnt, 2, "T6-ur-cnt-two-rises");
        image_index = 4'd2;                     // 图号变化 -> ur_cnt 清零
        repeat (4) @(negedge clk);
        expect_eq(dbg_skip[2:0], 0, "T6-ur-cnt-reset-by-index");

        if (errors == 0) $display("TB_MEDIA_PLAYER_CONTROL: ALL PASS");
        else             $display("TB_MEDIA_PLAYER_CONTROL: %0d ERRORS", errors);
        $finish;
    end

    initial begin
        #600_000_000;   // 600ms 看门狗
        $display("TB_MEDIA_PLAYER_CONTROL TIMEOUT n_req=%0d n_reload=%0d auto=%b",
                 n_req, n_reload, auto_mode);
        $finish;
    end
endmodule
