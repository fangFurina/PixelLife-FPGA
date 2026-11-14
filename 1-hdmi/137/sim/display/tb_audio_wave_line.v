/*********************************************************************
 * tb_audio_wave_line.v -- 40 S1 unit TB for the full-width waveform ribbon.
 *
 * Two independent chains: the RTL and this TB's integer model of the frozen
 * spec (low pass y += (x-y)>>4 per 48 kHz strobe, one buffer entry every 2nd
 * strobe, x3 gain, circular 800-entry buffer, phase-aligned read, segment
 * between entry[x] and entry[x+1] drawn as a +-4 px run at alpha 230).
 *
 * W1 folded : WAVE_EN=0 -> 0-cycle combinational pass-through, every cycle.
 * W2 image  : WAVE_EN=1 & mode_audio=0 -> out == in delayed by the SAME 3
 *             cycles for ALL 7 signals (rgb bit-exact).
 * W3 golden : mode_audio=1 -> every pixel equals the golden model, with the
 *             buffer loaded by a known strobe sequence and then FROZEN, so
 *             the expected line depends only on the frozen state (this is
 *             what makes the read phase alignment (wr_ptr + x) testable).
 * W4 stroke : the drawn run is asserted to span more than 8 rows somewhere
 *             (a flat 8 px stroke gives 9 rows: +-4 inclusive).
 * W5 write  : the buffer must change only on every 2nd strobe -- checked by
 *             the golden model itself, which models that cadence; a missed
 *             or doubled write shifts every later entry and W3 fails.
 *********************************************************************/
`timescale 1ns/1ps
module tb_audio_wave_line #(
    parameter WAVE_EN = 1
);
    localparam HMAX = 11'd1056, VMAX = 11'd628;
    localparam NLOAD = 6400;            // decimate by 4 -> 6400 strobes fill 800 entries

    reg clk = 1'b0;
    always #12 clk = ~clk;              // ~40 MHz

    reg rst_n = 1'b0;
    reg mode_audio = 1'b0;
    reg strobe = 1'b0;
    reg sig_live = 1'b1;          // 40 S3: 0 = hide the ribbon (no music)
    reg signed [15:0] sl = 16'sd0, sr = 16'sd0;

    reg        hs = 1'b0, vs = 1'b0, de = 1'b0;
    reg [10:0] hpos = 11'd0, vpos = 11'd0;
    reg [23:0] rgb_in = 24'd0;

    wire        hs_o, vs_o, de_o;
    wire [10:0] hpos_o, vpos_o;
    wire [23:0] rgb_o;

    audio_wave_line #(.WAVE_EN(WAVE_EN)) dut (
        .clk_pixel(clk), .rst_n(rst_n), .mode_audio(mode_audio),
        .sig_live(sig_live),
        .samp_strobe(strobe), .samp_l(sl), .samp_r(sr),
        .hs_in(hs), .vs_in(vs), .de_in(de), .hpos_in(hpos), .vpos_in(vpos),
        .rgb_in(rgb_in),
        .hs_out(hs_o), .vs_out(vs_o), .de_out(de_o),
        .hpos_out(hpos_o), .vpos_out(vpos_o), .rgb_out(rgb_o)
    );

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin hpos <= 11'd0; vpos <= 11'd0; end
        else if (hpos == 11'd1055) begin
            hpos <= 11'd0;
            vpos <= (vpos == 11'd627) ? 11'd0 : (vpos + 11'd1);
        end else hpos <= hpos + 11'd1;
    end
    always @* begin
        de  = (hpos < 11'd800) && (vpos < 11'd600);
        hs  = (hpos >= 11'd40) && (hpos < 11'd168);
        vs  = (vpos >= 11'd1)  && (vpos < 11'd5);
        rgb_in = {hpos[7:0], vpos[7:0], 8'h3C};
    end

    // ---- TB model of the write side ----
    reg signed [15:0] mlp = 16'sd0;
    reg [9:0]  mwr = 10'd0;
    reg [1:0]  mphc = 2'd0;          // decimate by 4 (variant D)
    reg signed [18:0] mwprev = 19'sd0;
    integer    mwv;
    reg signed [17:0] mbuf [0:799];
    integer    mj, mtmp;

    // NOTE: the function must not be called `tri` -- that is a Verilog net type
    // keyword and vlog rejects the declaration with a very misleading message.
    function integer triw; input integer j; integer p; begin
        p = j % 256;
        if (p < 128) triw = -16000 + (p * 250);
        else         triw =  16000 - ((p - 128) * 250);
    end endfunction

    // ---- expected pipeline (3 cycles) ----
    reg [23:0] rgb_d1, rgb_d2, rgb_d3;
    reg [10:0] hp_d1, hp_d2, hp_d3, vp_d1, vp_d2, vp_d3;
    reg        de_d1, de_d2, de_d3, hs_d1, hs_d2, hs_d3, vs_d1, vs_d2, vs_d3;
    always @(posedge clk) begin
        rgb_d1 <= rgb_in;  rgb_d2 <= rgb_d1;  rgb_d3 <= rgb_d2;
        hp_d1 <= hpos; hp_d2 <= hp_d1; hp_d3 <= hp_d2;
        vp_d1 <= vpos; vp_d2 <= vp_d1; vp_d3 <= vp_d2;
        de_d1 <= de; de_d2 <= de_d1; de_d3 <= de_d2;
        hs_d1 <= hs; hs_d2 <= hs_d1; hs_d3 <= hs_d2;
        vs_d1 <= vs; vs_d2 <= vs_d1; vs_d3 <= vs_d2;
    end

    // ---- golden model from the FROZEN buffer ----
    wire [10:0] xp_e = (hp_d3 <= 11'd799) ? hp_d3 : 11'd0;
    wire [11:0] a1_e = {1'b0, mwr} + {1'b0, xp_e};
    wire [10:0] ad1 = (a1_e >= 12'd800) ? (a1_e[10:0] - 11'd800) : a1_e[10:0];
    wire [11:0] a2_e = a1_e + 12'd1;
    wire [10:0] ad2 = (a2_e >= 12'd800) ? (a2_e[10:0] - 11'd800) : a2_e[10:0];
    reg signed [17:0] v1, v2;
    always @* begin
        v1 = mbuf[ad1];
        v2 = mbuf[ad2];
    end
    wire signed [24:0] p1_e = $signed({v1[17], v1}) * 19'sd90;
    wire signed [24:0] p2_e = $signed({v2[17], v2}) * 19'sd90;
    wire signed [24:0] o1_e = p1_e >>> 15;
    wire signed [24:0] o2_e = p2_e >>> 15;
    wire signed [11:0] ya_s = 12'sd330 + $signed(o1_e[11:0]);
    wire signed [11:0] yb_s = 12'sd330 + $signed(o2_e[11:0]);
    wire [10:0] ya = ya_s[11] ? 11'd0 : ((ya_s > 12'sd599) ? 11'd599 : ya_s[10:0]);
    wire [10:0] yb = yb_s[11] ? 11'd0 : ((yb_s > 12'sd599) ? 11'd599 : yb_s[10:0]);
    wire [10:0] ylo = (ya < yb) ? ya : yb;
    wire [10:0] yhi = (ya < yb) ? yb : ya;
    wire [10:0] ylo4 = (ylo >= 11'd4) ? (ylo - 11'd4) : 11'd0;
    wire [10:0] yhi4 = (yhi <= 11'd595) ? (yhi + 11'd4) : 11'd599;
    wire on_e = de_d3 && (hp_d3 <= 11'd798) && (vp_d3 >= ylo4) && (vp_d3 <= yhi4);
    wire [15:0] fw_r = {8'd0, 8'hE0} * {8'd0, 8'd230};
    wire [15:0] fw_g = {8'd0, 8'h8C} * {8'd0, 8'd230};
    wire [15:0] fw_b = {8'd0, 8'hF0} * {8'd0, 8'd230};
    wire [15:0] iw_e = 16'd255 - 16'd230;
    wire [15:0] sr_e = fw_r + {8'd0, rgb_d3[23:16]} * iw_e;
    wire [15:0] sg_e = fw_g + {8'd0, rgb_d3[15:8]}  * iw_e;
    wire [15:0] sb_e = fw_b + {8'd0, rgb_d3[7:0]}   * iw_e;
    // independent formula: integer /255 instead of the RTL's (x+1+(x>>8))>>8
    wire [7:0] wc_er = (fw_r + {8'd0, rgb_d3[23:16]} * iw_e) / 255;
    wire [7:0] wc_eg = (fw_g + {8'd0, rgb_d3[15:8]}  * iw_e) / 255;
    wire [7:0] wc_eb = (fw_b + {8'd0, rgb_d3[7:0]}   * iw_e) / 255;
    wire [23:0] wc_e = {wc_er, wc_eg, wc_eb};
    wire [23:0] exp_rgb = (mode_audio && sig_live && on_e) ? wc_e : rgb_d3;

    integer tick = 0;
    always @(posedge clk) tick = tick + 1;
    reg cmp_en = 1'b0;

    integer errors = 0;
    integer on_px = 0;
    integer run_len = 0, run_max = 0;
    integer k;
    // W6: where the ribbon sits once the buffer has decayed to silence
    reg     silent_mode = 1'b0;
    // NOTE: both counters start at 0 on purpose.  Writing -1 makes the
    // comparison `vp_d3 > hi_vp` an UNSIGNED compare (one operand unsigned =>
    // Verilog compares unsigned), so -1 becomes 0xFFFFFFFF and hi_vp never
    // updates -- the same signed/unsigned trap that bit the RTL.
    integer lo_vp = 9999, hi_vp = 0;
    integer sil_px = 0;
    // W6 counts pixels the LAYER ACTUALLY PAINTED (output != input), not the
    // geometric "in segment" flag -- the flag stays true while hidden.
    integer drawn_px = 0;

    always @(posedge clk) begin
        #1;
        if (rst_n && cmp_en && (tick > 100)) begin
            if (WAVE_EN == 0) begin
                if (rgb_o !== rgb_in || hs_o !== hs || vs_o !== vs ||
                    de_o !== de || hpos_o !== hpos || vpos_o !== vpos) begin
                    if (errors < 10) $display("W1 mismatch t=%0d", tick);
                    errors = errors + 1;
                end
            end else begin
                if (rgb_o !== exp_rgb || hs_o !== hs_d3 || vs_o !== vs_d3 ||
                    de_o !== de_d3 || hpos_o !== hp_d3 || vpos_o !== vp_d3) begin
                    if (errors < 6)
                        $display("W2/W3 mismatch t=%0d hpos=%0d vpos=%0d got=%06h exp=%06h ya=%0d yb=%0d",
                                 tick, hp_d3, vp_d3, rgb_o, exp_rgb, ya, yb);
                    errors = errors + 1;
                end
                if (mode_audio && de_d3 && (rgb_o !== rgb_d3)) drawn_px = drawn_px + 1;
                if (mode_audio && de_d3 && (hp_d3 < 11'd800)) begin
                    if (on_e) begin
                        on_px = on_px + 1;
                        run_len = run_len + 1;
                        if (run_len > run_max) run_max = run_len;
                        if (silent_mode) begin
                            sil_px = sil_px + 1;
                            if (vp_d3 > hi_vp) hi_vp = vp_d3;
                            if (vp_d3 < lo_vp) lo_vp = vp_d3;
                        end
                    end else run_len = 0;
                end else run_len = 0;
            end
        end
    end

    initial begin
        $display("### TB_AUDIO_WAVE_LINE start: WAVE_EN=%0d", WAVE_EN);
        rst_n = 1'b0; mode_audio = 1'b0;
        repeat (10) @(posedge clk);
        rst_n = 1'b1;
        repeat (50) @(posedge clk);

        // ---------------- load phase: fill the circular buffer --------------
        for (mj = 0; mj < NLOAD; mj = mj + 1) begin
            mtmp = triw(mj);
            sl = mtmp[15:0];
            sr = sl;
            // TB model of the same write side (variant D: tau6 / /4 / 2-pt box,
            // with the 41-S2 dead-zone rule: |dif| < 64 -> direct assign)
            begin : mlp_update
                integer d;
                d = mtmp - mlp;
                if (d > -64 && d < 64) mlp = mtmp;
                else                   mlp = mlp + (d >>> 6);
            end
            mwv = mlp + mlp + mlp;
            if (mphc == 2'd3) begin
                mbuf[mwr] = (mwv + mwprev) >>> 1;
                mwprev = mwv;
                mwr = (mwr == 10'd799) ? 10'd0 : (mwr + 10'd1);
            end
            mphc = mphc + 2'd1;
            strobe = 1'b1;
            @(posedge clk);
            strobe = 1'b0;
            repeat (7) @(posedge clk);
        end
        sl = 16'sd0; sr = 16'sd0;
        repeat (200) @(posedge clk);      // buffer and pointers now frozen
        $display("# loaded: mwr=%0d entries=%0d", mwr, NLOAD/2);
`ifndef WAVE_FOLDED
        // W5 also compares the RTL's own buffer against the model.  The probe
        // has to be compiled out for the EN=0 build: with WAVE_EN=0 the
        // module folds to the g_pass branch, so g_full does not exist and
        // vopt rejects the reference at load time (a runtime if would not
        // help -- hierarchical paths are resolved during elaboration).
        if (WAVE_EN != 0) begin
            run_len = 0;
            for (k = 0; k < 800; k = k + 1)
                if (mbuf[k] !== dut.g_full.wmem[k]) begin
                    if (run_len < 12)
                        $display("MBUF DIFF k=%0d rtl=%0d model=%0d", k, dut.g_full.wmem[k], mbuf[k]);
                    run_len = run_len + 1;
                end
            $display("# W5 buffer compare: rtl_wr_ptr=%0d model_wr=%0d differing entries=%0d", dut.g_full.wr_ptr, mwr, run_len);
            if (run_len != 0) begin
                $display("ERROR W5: the RTL buffer differs from the low-pass model");
                errors = errors + 1;
            end
            run_len = 0;
        end
`endif

        // ---------------- W2: image mode, 3 cycles ----------------
        mode_audio = 1'b0;
        repeat (10) @(posedge clk);
        cmp_en = 1'b1;
        repeat (2 * VMAX * HMAX) @(posedge clk);

        // ---------------- W3/W4: audio mode golden ----------------
        mode_audio = 1'b1;
        repeat (10) @(posedge clk);
        on_px = 0; run_max = 0;
        repeat (2 * VMAX * HMAX) @(posedge clk);

        if (WAVE_EN != 0) begin
            $display("# W3/W4: lit px=%0d max vertical run=%0d", on_px, run_max);
            if (on_px == 0) begin
                $display("ERROR W3: no waveform pixels drawn");
                errors = errors + 1;
            end
            if (run_max < 8) begin
                $display("ERROR W4: max run %0d < 8 (8 px stroke => 9 rows)", run_max);
                errors = errors + 1;
            end
        end

        // ---------------- W6: no music -> the ribbon must DISAPPEAR -----------
        // (40 S3.  The user's board report: with no music the bars vanish
        //  correctly but the ribbon stayed on screen as a flat lavender line,
        //  because the ribbon was rendering a zero signal with no activity
        //  gate.  It now takes the analyser's window-activity flag.)
        if (WAVE_EN != 0) begin
            sig_live = 1'b0;
            repeat (40) @(posedge clk);
            silent_mode = 1'b1;
            drawn_px = 0;
            repeat (2 * VMAX * HMAX) @(posedge clk);
            $display("# W6: sig_live=0 -> painted px=%0d (must be 0)", drawn_px);
            if (drawn_px != 0) begin
                $display("ERROR W6: ribbon still painted %0d px while sig_live=0", drawn_px);
                errors = errors + 1;
            end
            // and it must come back when the music does
            sig_live = 1'b1;
            drawn_px = 0;
            repeat (2 * VMAX * HMAX) @(posedge clk);
            $display("# W6: sig_live=1 -> painted px=%0d (must be > 0)", drawn_px);
            if (drawn_px == 0) begin
                $display("ERROR W6: ribbon did not come back after sig_live=1");
                errors = errors + 1;
            end
        end

        // ---------------- W7/W8 (41-S2): dead-zone fix ----------------
        // W7a: 4000 silent strobes -> lp == 0 EXACTLY (the pure IIR froze up to
        //      +-63 LSB away from the signal; the small-difference rule lands on 0).
        // W7b: +-31 square (max |dif| = 62 < 64) -> lp == mono at EVERY strobe
        //      (small-signal regime tracks exactly).
        // W8 : +-32000 square, at every strobe with |dif| >= 64 the RTL update
        //      must equal the ORIGINAL frozen formula (large-signal path
        //      bit-identical).  RTL-direct probe, no model involved.
`ifndef WAVE_FOLDED
        if (WAVE_EN != 0) begin : w78
            reg signed [15:0] lp_prev, lp_new;
            integer dif_i, w8_checks, mj2;
            w8_checks = 0;
            // ---- W7a: silence ----
            sl = 16'sd0; sr = 16'sd0;
            for (mj2 = 0; mj2 < 4000; mj2 = mj2 + 1) begin
                @(posedge clk); strobe = 1'b1;
                @(posedge clk); strobe = 1'b0;
                repeat (7) @(posedge clk);
            end
            lp_new = dut.g_full.lp;
            $display("# W7a: after 4000 silent strobes lp=%0d (must be 0)", lp_new);
            if (lp_new !== 16'sd0) begin
                $display("ERROR W7a: resting baseline lp=%0d != 0", lp_new);
                errors = errors + 1;
            end
            // ---- W7b: small square, exact tracking ----
            for (mj2 = 0; mj2 < 64; mj2 = mj2 + 1) begin
                sl = (mj2[0]) ? 16'sd31 : -16'sd31;
                sr = sl;
                @(posedge clk); strobe = 1'b1;
                @(posedge clk);
                strobe = 1'b0;
                #1;
                lp_new = dut.g_full.lp;
                if (lp_new !== sl) begin
                    if (errors < 20) $display("ERROR W7b: strobe %0d lp=%0d exp=%0d", mj2, lp_new, sl);
                    errors = errors + 1;
                end
                repeat (6) @(posedge clk);
            end
            $display("# W7b: +-31 square tracked exactly for 64 strobes");
            // ---- W8: large square, IIR steps must equal the original formula ----
            for (mj2 = 0; mj2 < 800; mj2 = mj2 + 1) begin
                sl = (mj2 % 200 < 100) ? 16'sd32000 : -16'sd32000;
                sr = sl;
                #1;
                lp_prev = dut.g_full.lp;
                dif_i   = $signed({sl[15], sl}) - $signed({lp_prev[15], lp_prev});
                @(posedge clk); strobe = 1'b1;
                @(posedge clk);
                strobe = 1'b0;
                #1;
                lp_new = dut.g_full.lp;
                if (dif_i >= 64 || dif_i <= -64) begin
                    w8_checks = w8_checks + 1;
                    if (lp_new !== (lp_prev + (dif_i >>> 6))) begin
                        if (errors < 20) $display("ERROR W8: strobe %0d lp %0d -> %0d, exp %0d",
                                                  mj2, lp_prev, lp_new, lp_prev + (dif_i >>> 6));
                        errors = errors + 1;
                    end
                end
                repeat (6) @(posedge clk);
            end
            $display("# W8: %0d large-difference IIR steps matched the original formula", w8_checks);
            if (w8_checks < 100) begin
                $display("ERROR W8: only %0d large-difference steps exercised", w8_checks);
                errors = errors + 1;
            end
            sl = 16'sd0; sr = 16'sd0;
        end
`endif

        if (errors == 0)
            $display("### TB_AUDIO_WAVE_LINE ALL PASS (W1/W2/W3/W4/W5/W6)");
        else
            $display("### TB_AUDIO_WAVE_LINE FAIL: %0d errors", errors);
        $finish;
    end

    initial begin
        #600_000_000;
        $display("### TB_AUDIO_WAVE_LINE FAIL: TIMEOUT");
        $finish;
    end
endmodule
