`timescale 1ns/1ps
// tb_sw3_mode.v -- E4 轮播模式迁移 (KEY3->SW3) 极性/跟随检查 (无 SD 卡, 只看 auto_mode 输出)
// 预期: auto_mode = ~SW3消抖电平 (sw_mode=0 -> 自动=1, sw_mode=1 -> 手动=0),
//       消抖约 20ms (ax_debounce FREQ=50 MAX_TIME=20), 模式切换后 ~25ms 内稳定;
//       复位后按钮消抖输出复位值 1 -> auto_mode 短暂为 0, 随后跟随 SW3.
// 54-A1: SW3 消抖与 auto_mode 随控制层迁入 media_player_control, 本 TB 改例化
//       控制层(存储侧默认空闲: reader_ready=1, scan/aud busy=0)。
//       原对 img_width/state_code 的检查属存储侧, 由 tb_wav_real/tb_wav_enum 覆盖。
module tb_sw3_mode;
    reg clk = 0, rst = 1;
    always #10 clk = ~clk;     // 50 MHz (sd_card_clk 同频)

    reg sw_mode = 0;           // SW3 原始电平
    wire next_req, reload_req, auto_mode;
    wire [3:0] dbg_skip;
    wire [15:0] ms_peak;

    media_player_control dut(
        .clk(clk), .rst(rst),
        .sw_mode(sw_mode), .key_next(1'b0), .period_ms(16'd3000),
        .reader_ready(1'b1), .scan_busy(1'b0), .aud_busy(1'b0),
        .load_error(1'b0), .image_index(4'd0), .dbg_skip_bmp(4'd0),
        .next_req(next_req), .reload_req(reload_req),
        .auto_mode(auto_mode), .dbg_skip(dbg_skip), .ms_peak_o(ms_peak)
    );

    integer errors = 0;
    task expect_mode(input integer t_ms, input integer exp); begin
        #(t_ms * 1_000_000);   // ms -> ns (timescale 1ns)
        if (auto_mode !== (exp != 0)) begin
            errors = errors + 1;
            $display("FAIL t=%0t sw=%b auto_mode=%b exp=%b", $time, sw_mode, auto_mode, exp);
        end
    end endtask

    initial begin
        #100 rst = 0;
        // 复位后: 消抖输出复位 1 -> auto_mode=0 (手动占位), 20ms 后跟随 SW3=0 -> 1
        expect_mode(10, 0);      // 10ms: 仍在消抖窗口, 占位手动
        expect_mode(20, 1);      // 累计 30ms: 已跟随 sw=0 -> 自动
        sw_mode = 1;             // 拨手动
        expect_mode(25, 0);      // ~55ms: 跟随 sw=1 -> 手动
        sw_mode = 0;             // 拨回自动
        expect_mode(25, 1);      // ~80ms: 跟随 sw=0 -> 自动
        // 80ms << 3000ms 周期: 期间不应有任何 next_req/reload_req
        if (next_req !== 1'b0 || reload_req !== 1'b0) begin
            errors = errors + 1;
            $display("FAIL unexpected req pulse before first period");
        end

        if (errors == 0) $display("TB_SW3_MODE: ALL PASS");
        else             $display("TB_SW3_MODE: %0d ERRORS", errors);
        $finish;
    end
endmodule
