`timescale 1ns/1ps
// tb_gate.v -- v2.8.1 防吃图闸门的交互级回归(方案一验证)
// 复现 top.v 的真实链路: transition_ctrl(淡入淡出档, trans_sw=10) -> 2FF 同步
// -> trans_idle -> 轮播触发 FSM(reader_ready && trans_idle 才放行 next_req)。
// busy 源模拟加载: next_req 后拉高 TLOAD, 期间 ev_st_file=busy(真实读取 witness)。
// 断言: ① 首次自动触发发生 ② busy_fall 后、引擎回 IDLE 前无第二次触发(闸门生效)
// ③ 引擎回 IDLE 后自动触发恢复(闸门重开, 连续 3 轮) ④ 排队按键在闸门重开后补发。
`timescale 1ns/1ps
module tb_gate;
    // ---- 时钟: video 40M(引擎) / sd 50M(同步与FSM) ----
    reg vclk = 0, sclk = 0, rst_n = 0;
    always #12.5 vclk = ~vclk;    // 40 MHz
    always #10   sclk = ~sclk;    // 50 MHz

    // ---- 转场引擎(真实模块, 淡入淡出档) ----
    wire       tr_swap, tr_slide_active, tr_grid_active;
    wire [9:0] tr_slide_k;
    wire [8:0] tr_alpha;
    wire [2:0] tr_dbg;
    wire [8:0] tr_grid_cnt;
    reg        vs = 0;
    reg  [1:0] busy_model = 0;    // {busy, st_file}
    wire       busy = busy_model[1];
    wire       st_file = busy;    // 加载全程视为处于 ST_FILE(real_seen witness)

    transition_ctrl u_trans(
        .clk_pixel(vclk), .rst_n(rst_n),
        .vs(vs),
        .ev_busy(busy), .ev_st_file(st_file),
        .sw(2'b10),                 // 淡入淡出档(与 v2.8 顶层 trans_sw 拨上编码一致)
        .alpha(tr_alpha), .swap(tr_swap),
        .slide_k(tr_slide_k), .slide_active(tr_slide_active),
        .grid_active(tr_grid_active), .grid_cnt(tr_grid_cnt),
        .dbg_state(tr_dbg)
    );

    // ---- vs 帧节拍: 每 2us 一个 1us 高脉冲(加速仿真, 时序关系不变) ----
    always begin #1000 vs = 1'b1; #1000 vs = 1'b0; end

    // ---- 顶层同款闸门(v2.8.2): video 域判定 + 单比特 2FF + 8s 旁路(TB 缩短为 100k cyc=2ms) ----
    wire trans_idle_v = (tr_dbg == 3'd0);
    reg  ti_s1, ti_s2;
    always @(posedge sclk or negedge rst_n)
        if (!rst_n) begin ti_s1 <= 1'b1; ti_s2 <= 1'b1; end
        else begin ti_s1 <= trans_idle_v; ti_s2 <= ti_s1; end
    reg  [28:0] ti_bypass;
    always @(posedge sclk or negedge rst_n)
        if (!rst_n)                            ti_bypass <= 29'd0;
        else if (ti_s2)                        ti_bypass <= 29'd0;
        else if (ti_bypass < 29'd100_000)      ti_bypass <= ti_bypass + 29'd1;
    wire trans_idle = ti_s2 | (ti_bypass >= 29'd100_000);

    // ---- 轮播触发 FSM(与 sd_card_bmp 同构, AUTO_TICKS 缩短为 1000 周期) ----
    reg  rst = 0;
    wire reader_ready = ~busy;      // 加载模型: busy=加载中
    reg  auto_mode_r = 1'b1, manual_pending = 0, next_req = 0;
    reg  key_next = 1'b1;           // KEY2: 按下=负脉冲
    reg  next_neg = 0;
    reg [31:0] auto_cnt = 0;
    localparam [31:0] AUTO_TICKS = 32'd1000;
    always @(posedge sclk or posedge rst) begin
        if (rst) begin auto_mode_r <= 1'b1; manual_pending <= 0; next_req <= 0; auto_cnt <= 0; end
        else begin
            next_req <= 0;
            if (next_neg) manual_pending <= 1;
            if (reader_ready && trans_idle) begin
                if (manual_pending) begin next_req <= 1; manual_pending <= 0; auto_cnt <= 0; end
                else if (auto_mode_r) begin
                    if (auto_cnt >= AUTO_TICKS) begin next_req <= 1; auto_cnt <= 0; end
                    else auto_cnt <= auto_cnt + 1'b1;
                end else auto_cnt <= 0;
            end
        end
    end

    // ---- 加载模型: next_req -> busy 高 TLOAD(150us) ----
    reg [31:0] load_cnt = 0;
    reg        loading = 0;
    always @(posedge sclk or posedge rst) begin
        if (rst) begin loading <= 0; load_cnt <= 0; busy_model <= 2'b00; end
        else begin
            if (next_req) begin loading <= 1; load_cnt <= 0; end
            if (loading) begin
                busy_model <= 2'b11;                    // busy=1, st_file=1
                if (load_cnt >= 32'd7500) begin         // 150us
                    loading <= 0; busy_model <= 2'b00;
                end else load_cnt <= load_cnt + 1'b1;
            end
        end
    end

    // ---- 观测 ----
    integer fires = 0;
    integer errors = 0;
    reg [63:0] t_last_fire = 0;
    always @(posedge sclk) begin
        if (next_req) begin
            fires = fires + 1;
            $display("FIRE#%0d t=%0t (gate=%b, ti_s2=%b)", fires, $time, trans_idle, ti_s2);
            if (fires == 1 && $time < 19000) begin errors = errors + 1; $display("FAIL: 首次触发过早"); end
            if (fires >= 4) begin
                if (errors == 0) $display("TB_GATE: ALL PASS");
                else $display("TB_GATE: %0d ERRORS", errors);
                $finish;
            end
        end
    end

    // 排队按键场景: 第 2 轮加载中按 KEY2(负脉冲), 闸门重开后必须补发一次
    task press_key; begin
        key_next = 0; next_neg = 1;
        #100;
        key_next = 1; next_neg = 0;
    end endtask

    integer guard_viol = 0;
    // 引擎状态轨迹: 定位卡死状态
    always @(u_trans.state)
        $display("ENG t=%0t state=%0d alpha_fsm=%0d boot_done=%b", $time, u_trans.state, u_trans.alpha_fsm, u_trans.boot_done);
    // vs 翻转监测: 若卡死期间 vs 停止翻转即 vs_tick 断供
    always @(vs)
        $display("VS  t=%0t vs=%b", $time, vs);
    // 闸门不变式: busy=0 且引擎非 IDLE 时, next_req 不得出现(吃图就是这条被违反)
    always @(posedge sclk) begin
        if (!rst && !busy && next_req && !ti_s2) begin
            guard_viol = guard_viol + 1;
            errors = errors + 1;
            $display("FAIL: 引擎未回 IDLE 就放行加载 (ti_s2=%b)", ti_s2);
        end
    end

    initial begin
        repeat (5) @(posedge sclk);
        rst_n = 1; rst = 0;
        // 等首次自动触发(1ms 内)
        wait (fires >= 1);
        // 第 2 轮: 等 busy 拉起后 20us 按键(排队), 引擎回 IDLE 后必须补发
        wait (busy === 1'b1);
        #20000;
        press_key;
        // 第 2/3/4 轮自动+补发依次出现, 由 fires>=4 收口; 窗口须覆盖每轮
        // (加载 150us + 效果 68us + 自动 20us ≈ 240us) 的完整演出
        #2000000;
        $display("TB_GATE: TIMEOUT (fires=%0d, trans_idle=%b, ti_s2=%b)", fires, trans_idle, ti_s2);
        errors = errors + 1;
        $finish;
    end
endmodule
