// tb_transition.v -- unit TB for transition_ctrl + av_blend (16, extension E2)
// Frame tick is accelerated (400 clk = 10 us per "frame"); the engines are
// frame-driven so only the tick count matters, not wall time.
// Checks (E2 doc 8.1):
//   T0 boot gate            : alpha output forced 0 until first load done
//   T1 legacy (mode 11)     : busy cycle causes no swap (engine stays IDLE --
//                             the original coverage-scan transition owns the
//                             display in this mode; top muxes bases to region A
//                             and forces alpha passthrough outside this TB);
//                             boot gate lifts at busy fall
//   T2 fade                 : alpha monotonic 256->0->256, step 16/frame,
//                             exactly one swap at the alpha==0 tick
//   T3 slide (mode 00)      : slide_k 600,560,...,0 (step 40), alpha stays 256,
//                             exactly one swap at the k==0 tick
//   T9 grid (mode 01)       : swap at entry, then +10 tiles/frame (2/3 strip
//                             per frame, 30 frames, scattered 2D order);
//                             alpha stays 256, one swap per round
//   T4 watchdog             : busy stuck 180+ frames -> IDLE, alpha 256
//   T5 failed round         : busy cycle with no ST_FILE -> silent (no swap)
//   T6 interrupt            : busy rising mid-FADE_OUT -> alpha back to 256 at
//                             once, ARMED again, later round completes normally
//   T7 exclusivity          : mid-fade SW flips to legacy -> running round still
//                             completes exactly once (mode latched at ARMED);
//                             next legacy round leaves the engine idle
//   T8 in-flight legacy     : load STARTS in legacy (writes display region), mode
//                             flips mid-load -> round completes silently (no swap,
//                             no effect); the next new-engine round runs normally
//   blend model (always on) : rgb_out == (c*alpha)/256 per channel every cycle
//                             (integer division = independent formulation)
`timescale 1ns/1ps
module tb_transition;
    localparam integer FRAME_LEN = 400;   // clks per frame tick (accelerated)
    localparam integer VS_HIGH   = 20;

    reg clk = 1'b0;
    reg rst_n = 1'b0;
    reg vs;
    reg busy = 1'b0;
    reg st_file = 1'b0;
    reg [1:0] sw = 2'b00;

    wire [8:0]  alpha;
    wire        swap;
    wire [9:0]  slide_k;
    wire        slide_active;
    wire        grid_active;
    wire [8:0]  grid_cnt;
    wire [2:0]  dbg_state;

    transition_ctrl dut (
        .clk_pixel      (clk),
        .rst_n          (rst_n),
        .vs             (vs),
        .ev_busy        (busy),
        .ev_st_file     (st_file),
        .sw             (sw),
        .alpha          (alpha),
        .swap           (swap),
        .slide_k        (slide_k),
        .slide_active   (slide_active),
        .grid_active    (grid_active),
        .grid_cnt       (grid_cnt),
        .dbg_state      (dbg_state)
    );

    always #12.5 clk = ~clk;   // 40 MHz

    // ---- frame tick generator: vs low first, high tail; falling edge at wrap ----
    reg [8:0] vs_cnt;
    always @(posedge clk or negedge rst_n)
        if (!rst_n)                vs_cnt <= 9'd0;
        else if (vs_cnt == FRAME_LEN-1) vs_cnt <= 9'd0;
        else                       vs_cnt <= vs_cnt + 9'd1;
    always @* vs = (vs_cnt >= VS_HIGH);
    // fires at the same posedge the DUT processes its vs_tick (vs sampled low:
    // vs_cnt wrapped to 0 on the previous edge, so vs is now 0 while vs_d is 1)
    event ev_tick;
    always @(posedge clk) if (vs_cnt == 9'd0) -> ev_tick;

    // ---- swap pulse counter ----
    integer swap_cnt = 0;
    always @(posedge clk) if (swap) swap_cnt = swap_cnt + 1;

    // ---- av_blend + always-on independent blend model ----
    reg chk_en = 1'b0;
    reg [23:0] rgb_in = 24'd0;
    wire [23:0] rgb_out;
    wire hs_b, vs_b, de_b;
    wire [10:0] hpos_b, vpos_b;
    av_blend ub (
        .clk_pixel(clk), .rst_n(rst_n), .alpha(alpha),
        .rgb_in(rgb_in), .hs_in(1'b0), .vs_in(vs), .de_in(1'b1),
        .hpos_in(11'd0), .vpos_in(11'd0),
        .rgb_out(rgb_out), .hs_out(hs_b), .vs_out(vs_b), .de_out(de_b),
        .hpos_out(hpos_b), .vpos_out(vpos_b)
    );
    // pattern with all-bit activity
    always @(posedge clk) if (!rst_n) rgb_in <= 24'd0; else rgb_in <= rgb_in + 24'h030701;

    reg [23:0] rgb_q;
    reg [8:0]  alpha_q;
    always @(posedge clk) begin
        rgb_q   <= rgb_in;
        alpha_q <= alpha;
    end
    function [23:0] blend_exp(input [23:0] c, input [8:0] a);
        integer t0, t1, t2;
        reg [7:0] r0, r1, r2;
        begin
            t0 = c[23:16] * a;
            t1 = c[15:8]  * a;
            t2 = c[7:0]   * a;
            r0 = t0 / 256;
            r1 = t1 / 256;
            r2 = t2 / 256;
            blend_exp = {r0, r1, r2};
        end
    endfunction
    // compare on negedge (pipeline settled): rgb_out reflects rgb_q/alpha_q
    integer err = 0;
    always @(negedge clk)
        if (chk_en && (rgb_out !== blend_exp(rgb_q, alpha_q))) begin
            err = err + 1;
            $display("TB-TR BLEND MISMATCH t=%0t in=%h a=%0d out=%h exp=%h",
                     $time, rgb_q, alpha_q, rgb_out, blend_exp(rgb_q, alpha_q));
        end
    // P7 premise guard: every alpha the FSM can emit must be a multiple of 16
    // (the shift-add identity only holds on that domain)
    always @(negedge clk)
        if (chk_en && rst_n && alpha[3:0] != 4'd0) begin
            err = err + 1;
            $display("TB-TR ALPHA-PREMISE t=%0t alpha=%0d not multiple of 16",
                     $time, alpha);
        end

    // ---- T10: P7 shift-add oracle -- full c x k scan on a dedicated instance ----
    // Expected value is computed independently as (c*k)>>4 (integer division by
    // 16), NOT by re-deriving the old multiply. Each channel sweeps all 256
    // input values for every k in [0,16]: r = c, g = 255-c, b = c+128 (mod 256).
    reg [8:0]  sc_alpha = 9'd0;
    reg [23:0] sc_rgb = 24'd0;
    wire [23:0] sc_out;
    av_blend uscan (
        .clk_pixel(clk), .rst_n(rst_n), .alpha(sc_alpha),
        .rgb_in(sc_rgb), .hs_in(1'b0), .vs_in(1'b0), .de_in(1'b1),
        .hpos_in(11'd0), .vpos_in(11'd0),
        .rgb_out(sc_out), .hs_out(), .vs_out(), .de_out(),
        .hpos_out(), .vpos_out()
    );

    // ---- helpers ----
    integer i;
    integer exp_a;
    task chk(input cond, input [255:0] msg);
        if (!cond) begin
            err = err + 1;
            $display("TB-TR FAIL t=%0t %0s", $time, msg);
        end
    endtask

    task do_load(input integer frames, input integer real_load);
        begin
            @(negedge clk) busy = 1'b1;
            st_file = (real_load != 0);
            repeat (frames) @ev_tick;
            @(negedge clk) begin busy = 1'b0; st_file = 1'b0; end
        end
    endtask

    // ---- stimulus ----
    initial begin
        repeat (10) @(posedge clk);
        rst_n = 1'b1;
        repeat (3) @ev_tick;
        chk_en = 1'b1;

        // T0: boot gate holds alpha at 0 before the first completed load
        chk(alpha == 9'd0, "T0 boot gate: alpha should be 0");

        // T1: legacy round (mode 11): no swap; boot gate lifts at busy fall
        sw = 2'b11;
        do_load(3, 1);
        repeat (2) @ev_tick;
        chk(swap_cnt == 0, "T1 legacy: swap_cnt should be 0");
        chk(dbg_state == 3'd0, "T1 legacy: should stay IDLE");
        chk(alpha == 9'd256, "T1 legacy: alpha should lift to 256");

        // T2: new-engine fade round (mode 01)
        sw = 2'b10;
        do_load(3, 1);
        wait (dbg_state == 3'd3);   // FADE_OUT entered
        exp_a = 256;
        for (i = 0; i < 16; i = i + 1) begin
            @ev_tick; #1;
            exp_a = exp_a - 16;
            chk(alpha == exp_a, "T2 fade-out alpha step");
        end
        chk(alpha == 9'd0,  "T2 fade-out ends at 0");
        @(posedge clk); #1;   // swap pulse is counted one cycle later
        chk(swap_cnt == 1,  "T2 exactly one swap at alpha==0");
        chk(dbg_state == 3'd4, "T2 should enter FADE_IN");
        for (i = 0; i < 16; i = i + 1) begin
            @ev_tick; #1;
            exp_a = exp_a + 16;
            chk(alpha == exp_a, "T2 fade-in alpha step");
        end
        chk(alpha == 9'd256, "T2 fade-in ends at 256");
        chk(dbg_state == 3'd0, "T2 back to IDLE");
        chk(swap_cnt == 1, "T2 swap count still 1");
        repeat (2) @ev_tick;
        chk(alpha == 9'd256, "T2 alpha stable in IDLE");

        // T3: new-engine slide round (mode 00)
        sw = 2'b00;
        do_load(3, 1);
        wait (dbg_state == 3'd5);   // SLIDE entered
        #1;
        chk(slide_active == 1'b1, "T3 slide_active should be 1");
        chk(slide_k == 10'd600,   "T3 slide_k starts at 600");
        chk(alpha == 9'd256,      "T3 alpha stays 256 in slide");
        for (i = 1; i <= 14; i = i + 1) begin
            @ev_tick; #1;
            chk(slide_k == 10'd600 - i*40, "T3 slide_k step 40");
            chk(alpha == 9'd256, "T3 alpha stays 256 in slide");
        end
        @ev_tick; #1;               // k==40 tick: finishes the slide
        chk(slide_k == 10'd0, "T3 slide_k ends at 0");
        chk(slide_active == 1'b0, "T3 slide_active cleared");
        @(posedge clk); #1;   // swap pulse is counted one cycle later
        chk(swap_cnt == 2, "T3 exactly one more swap at k==0");
        chk(dbg_state == 3'd0, "T3 back to IDLE");
        repeat (2) @ev_tick;
        chk(alpha == 9'd256, "T3 alpha stays 256 after slide");

        // T4: watchdog -- busy stuck 200 frames with no data
        sw = 2'b10;
        @(negedge clk) busy = 1'b1;
        st_file = 1'b0;
        repeat (200) @ev_tick;
        @(negedge clk) busy = 1'b0;
        repeat (2) @ev_tick;
        chk(dbg_state == 3'd0, "T4 watchdog returns to IDLE");
        chk(alpha == 9'd256, "T4 watchdog restores alpha 256");
        chk(swap_cnt == 2, "T4 watchdog: no swap");

        // T5: failed round -- busy cycle without any ST_FILE: silent
        sw = 2'b10;
        do_load(3, 0);
        repeat (4) @ev_tick;
        chk(dbg_state == 3'd0, "T5 failed round stays IDLE");
        chk(swap_cnt == 2, "T5 failed round: no swap");
        chk(alpha == 9'd256, "T5 failed round: alpha unchanged");

        // T6: interrupt -- busy rises mid-fade-out
        sw = 2'b10;
        do_load(3, 1);
        wait (dbg_state == 3'd3);   // FADE_OUT
        repeat (3) @ev_tick;        // a few steps down
        #1;
        chk(alpha < 9'd256, "T6 fade-out in progress");
        @(negedge clk) busy = 1'b1; // interrupting load starts
        st_file = 1'b0;
        @(posedge clk); #1;         // busy_rise processed at this edge
        chk(alpha == 9'd256, "T6 interrupt restores alpha at once");
        chk(dbg_state == 3'd1, "T6 interrupt re-enters ARMED");
        repeat (3) @ev_tick;
        chk(alpha == 9'd256, "T6 alpha stays 256 while ARMED");
        st_file = 1'b1;             // the interrupting load really writes
        repeat (3) @ev_tick;
        @(negedge clk) begin busy = 1'b0; st_file = 1'b0; end
        wait (dbg_state == 3'd3);   // effect runs again
        exp_a = 256;
        for (i = 0; i < 16; i = i + 1) begin
            @ev_tick; #1;
            exp_a = exp_a - 16;
            chk(alpha == exp_a, "T6 second fade-out steps");
        end
        for (i = 0; i < 16; i = i + 1) begin
            @ev_tick; #1;
            exp_a = exp_a + 16;
        end
        chk(dbg_state == 3'd0, "T6 second round completes");
        chk(alpha == 9'd256, "T6 alpha back to 256");
        chk(swap_cnt == 3, "T6 exactly one swap for the completed round");

        // T7: exclusivity -- flip to legacy (mode 11) mid-fade: the armed round
        // still completes exactly once, and a legacy round afterwards stays idle
        sw = 2'b10;
        do_load(3, 1);
        wait (dbg_state == 3'd3);   // FADE_OUT running
        repeat (4) @ev_tick;
        sw = 2'b11;                 // user flips both SW to legacy mid-transition
        exp_a = 256 - 16*4;         // alpha already stepped down during the 4 ticks
        for (i = 0; i < 16; i = i + 1) begin
            @ev_tick; #1;
            if (exp_a > 0) begin   // alpha reaches 0 mid-loop; FIN frames after
                exp_a = exp_a - 16;
                chk(alpha == exp_a, "T7 fade-out completes after mode flip");
            end
        end
        for (i = 0; i < 16; i = i + 1) begin
            @ev_tick; #1;
        end
        chk(dbg_state == 3'd0, "T7 armed round finishes in IDLE");
        @(posedge clk); #1;
        chk(swap_cnt == 4, "T7 armed round swapped exactly once");
        do_load(3, 1);              // legacy round: engine must stay idle
        repeat (4) @ev_tick;
        chk(dbg_state == 3'd0, "T7 legacy round: engine stays IDLE");
        chk(swap_cnt == 4, "T7 legacy round: no swap");
        chk(alpha == 9'd256, "T7 legacy round: engine alpha stays 256");

        // T8: load started in legacy mode (arm_hidden=0), mode flipped mid-load:
        // the round wrote the DISPLAY region -- completing it with an effect would
        // swap to the stale hidden region (v2.4.1 board bug). Must stay silent.
        sw = 2'b11;
        @(negedge clk) busy = 1'b1;
        st_file = 1'b1;
        repeat (1) @ev_tick;        // busy rise sampled in legacy mode
        sw = 2'b10;                 // flip to new engine mid-load
        repeat (2) @ev_tick;
        @(negedge clk) begin busy = 1'b0; st_file = 1'b0; end
        repeat (4) @ev_tick;
        chk(dbg_state == 3'd0, "T8 in-flight legacy round: no effect");
        chk(swap_cnt == 4, "T8 in-flight legacy round: no swap");
        chk(alpha == 9'd256, "T8 in-flight legacy round: alpha 256");
        // the next genuine new-engine round runs normally again
        do_load(3, 1);
        wait (dbg_state == 3'd3);
        exp_a = 256;
        for (i = 0; i < 16; i = i + 1) begin
            @ev_tick; #1;
            exp_a = exp_a - 16;
            chk(alpha == exp_a, "T8 next round fade-out steps");
        end
        for (i = 0; i < 16; i = i + 1) begin
            @ev_tick; #1;
        end
        chk(dbg_state == 3'd0, "T8 next round completes");
        @(posedge clk); #1;
        chk(swap_cnt == 5, "T8 next round swapped exactly once");
        chk(alpha == 9'd256, "T8 next round alpha back to 256");

        // T9: grid round (mode 01 = SW1 up, SW2 down): swap-first scattered
        // mosaic -- swap at entry, cnt 0->300 step 20 (15 frames), one swap total
        sw = 2'b01;
        do_load(3, 1);
        wait (dbg_state == 3'd6);   // GRID entered
        @(posedge clk); #1;         // entry beat: swap already pulsed
        chk(grid_active == 1'b1, "T9 grid_active should be 1");
        chk(grid_cnt == 9'd0, "T9 grid_cnt starts at 0 (all black)");
        chk(alpha == 9'd256, "T9 alpha stays 256 in grid");
        chk(swap_cnt == 6, "T9 swap fires at entry (one black beat)");
        for (i = 1; i <= 30; i = i + 1) begin
            @ev_tick; #1;
            if (i < 30)
                chk(grid_cnt == 9'd10*i, "T9 grid_cnt step 10 per frame");
            else begin
                chk(grid_cnt == 9'd300, "T9 grid_cnt ends at 300");
                chk(grid_active == 1'b0, "T9 grid_active cleared at 300");
            end
            chk(alpha == 9'd256, "T9 alpha stays 256 in grid");
        end
        chk(dbg_state == 3'd0, "T9 back to IDLE");
        chk(swap_cnt == 6, "T9 exactly one swap for the whole round");
        repeat (2) @ev_tick;

        // T10: full c x k scan (255*17 = 4335 vectors) against (c*k)>>4
        begin : t10_scan
            integer kv, iv;
            reg [7:0] c_r, g_r, b_r;
            reg [7:0] er0, eg0, eb0;
            for (kv = 0; kv <= 16; kv = kv + 1) begin
                for (iv = 0; iv <= 255; iv = iv + 1) begin
                    @(negedge clk);
                    c_r = iv;
                    g_r = ~c_r;
                    b_r = c_r + 8'd128;
                    sc_alpha = 9'd16 * kv;
                    sc_rgb   = {c_r, g_r, b_r};
                    @(posedge clk); #1;
                    er0 = (c_r * kv) >> 4;
                    eg0 = (g_r * kv) >> 4;
                    eb0 = (b_r * kv) >> 4;
                    if (sc_out !== {er0, eg0, eb0}) begin
                        err = err + 1;
                        $display("TB-TR T10 MISMATCH iv=%0d kv=%0d out=%h exp=%h",
                                 iv, kv, sc_out, {er0, eg0, eb0});
                    end
                end
            end
        end

        repeat (4) @ev_tick;
        if (err == 0) $display("TB-TR ALL PASS");
        else          $display("TB-TR FAILED err=%0d", err);
        $finish;
    end

    initial begin
        #10_000_000;   // 10 ms wall: watchdog test needs ~2 ms
        $display("TB-TR TIMEOUT err=%0d", err);
        $finish;
    end
endmodule
