// tb_osd_subtitle.v -- verify OSD overlay: alignment, band dim, glyph bits,
// per-frame left shift by SPEED, and offset wrap-around. Dumps band rows of
// 3 frames as PPM files for eyeball check.
// v2 fixes: capA derived from frame parity (no X), assertions gated by tick,
// diagnostics on frame boundaries.
`timescale 1ns/1ps
module tb_osd_subtitle;
    reg clk = 1'b0;
    reg rst_n = 1'b0;
    reg hs_in = 1'b0, vs_in = 1'b0, de_in = 1'b0;
    reg [10:0] hpos_in = 11'd0, vpos_in = 11'd0;
    reg [23:0] rgb_in = 24'd0;
    // 40 S1: subtitle enable (0 = bit-exact pixel pass-through, delay unchanged)
    reg        en = 1'b1;
    wire hs_out, vs_out, de_out;
    wire [10:0] hpos_out, vpos_out;
    wire [23:0] rgb_out;

    osd_subtitle #(.SPEED(1)) dut (
        .environment(34'd0), .clk_pixel(clk), .rst_n(rst_n), .en(en),
        .hs_in(hs_in), .vs_in(vs_in), .de_in(de_in),
        .hpos_in(hpos_in), .vpos_in(vpos_in), .rgb_in(rgb_in),
        .hs_out(hs_out), .vs_out(vs_out), .de_out(de_out),
        .hpos_out(hpos_out), .vpos_out(vpos_out), .rgb_out(rgb_out)
    );

    always #12.5 clk = ~clk;   // 40 MHz

    // ---- stream generator: 1056x628 total, active 800x600 ----
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            hpos_in <= 11'd0;
            vpos_in <= 11'd0;
        end else if (hpos_in == 11'd1055) begin
            hpos_in <= 11'd0;
            vpos_in <= (vpos_in == 11'd627) ? 11'd0 : (vpos_in + 11'd1);
        end else begin
            hpos_in <= hpos_in + 11'd1;
        end
    end
    always @* begin
        de_in  = (hpos_in < 11'd800) && (vpos_in < 11'd600);
        hs_in  = (hpos_in >= 11'd40) && (hpos_in < 11'd168);
        vs_in  = (vpos_in >= 11'd1)  && (vpos_in < 11'd5);
        rgb_in = {hpos_in[7:0], vpos_in[7:0], 8'h40};
    end

    // ---- expected pipeline (2 cycles) ----
    reg [23:0] rgb_d1, rgb_d2;
    reg [10:0] hpos_d1, hpos_d2, vpos_d1, vpos_d2;
    reg de_d1, de_d2;
    reg hs_d1, hs_d2, vs_d1, vs_d2;
    always @(posedge clk) begin
        rgb_d1  <= rgb_in;   rgb_d2  <= rgb_d1;
        hpos_d1 <= hpos_in;  hpos_d2 <= hpos_d1;
        vpos_d1 <= vpos_in;  vpos_d2 <= vpos_d1;
        de_d1   <= de_in;    de_d2   <= de_d1;
        hs_d1   <= hs_in;    hs_d2   <= hs_d1;
        vs_d1   <= vs_in;    vs_d2   <= vs_d1;
    end

    wire [11:0] dx_e     = hpos_d2 + dut.offset;   // full-width hpos (match RTL v2.1 fix)
    wire in_text_e  = (dx_e >= 12'd800) && (dx_e < 12'd1040);
    wire [11:0] u12_e    = dx_e - 12'd800;
    wire [3:0]  char_e   = u12_e[7:4];
    wire [3:0]  px_e     = u12_e[3:0];
    wire [3:0]  grow_e   = vpos_d2[3:0];
    wire in_glyph_e = de_d2 && (vpos_d2 >= 11'd560) && (vpos_d2 < 11'd576);
    wire in_band_e  = de_d2 && (vpos_d2 >= 11'd552) && (vpos_d2 < 11'd584);
    wire [15:0] glyph_e;
    font_rom u_rom_exp(.char_idx({2'b0,char_e}), .row(grow_e), .glyph(glyph_e));
    wire [15:0] bold_e = glyph_e | {glyph_e[14:0], 1'b0};
    wire on_e  = in_glyph_e && in_text_e && bold_e[4'd15 - px_e];
    // band = 50% black == per-channel (c*128)>>8 (match RTL; must NOT be a
    // whole-vector >>1, which leaks R/G LSBs across channel boundaries)
    wire [16:0] exp_r = rgb_d2[23:16] * 9'd128;
    wire [16:0] exp_g = rgb_d2[15:8]  * 9'd128;
    wire [16:0] exp_b = rgb_d2[7:0]   * 9'd128;
    wire [23:0] band_e = {exp_r[15:8], exp_g[15:8], exp_b[15:8]};
    wire [23:0] exp_rgb = on_e ? 24'hFFFFFF : (in_band_e ? band_e : rgb_d2);

    integer tick = 0;
    always @(posedge clk) tick = tick + 1;

    integer err = 0;
    always @(posedge clk) begin
        #1;
        // en=0 turns the overlay into a pass-through, so the overlay golden
        // model only applies while the subtitle is enabled (the T6 block below
        // checks the en=0 case against the plain 2-cycle delay instead).
        if (rst_n && en && tick > 100 && (rgb_out !== exp_rgb)) begin
            err = err + 1;
            if (err <= 10)
                $display("MISMATCH tick=%0d hpos=%0d vpos=%0d got=%06h exp=%06h",
                         tick, hpos_d2, vpos_d2, rgb_out, exp_rgb);
        end
    end

    // ---- frame counter + band capture (parity-selected target, no X) ----
    reg [31:0] frame_cnt = 0;
    always @(posedge clk) begin
        if (hpos_in == 11'd0 && vpos_in == 11'd0)
            frame_cnt <= frame_cnt + 32'd1;
    end
    // capture on the OUTPUT stream; frame_cnt at capture time identifies the
    // frame the pixel belongs to (output lags input by 2 cycles, same frame
    // except 2 trailing blanking pixels which are never captured).
    wire capA = (frame_cnt[0] == 1'b0);   // even frame -> bandA, odd -> bandB
    reg [23:0] bandA [0:31][0:799];
    reg [23:0] bandB [0:31][0:799];
    always @(posedge clk) begin
        if (rst_n && de_out && vpos_out >= 11'd552 && vpos_out < 11'd584) begin
            if (capA) bandA[vpos_out - 11'd552][hpos_out] <= rgb_out;
            else      bandB[vpos_out - 11'd552][hpos_out] <= rgb_out;
        end
    end

    // ---- compare newest frame vs previous: TEXT MASK shifts 1px left ----
    // Only the text layer satisfies the translation relation; the dim band
    // follows the moving background gradient, so compare text masks only.
    integer bad, x, y;
    reg ma, mb;
    task do_compare;
        begin
            bad = 0;
            if (frame_cnt[0] == 1'b0) begin
                // frame_cnt even at boundary -> newest frame even -> in bandA
                for (y = 0; y < 32; y = y + 1)
                    for (x = 0; x < 799; x = x + 1) begin
                        ma = (bandA[y][x]   === 24'hFFFFFF);
                        mb = (bandB[y][x+1] === 24'hFFFFFF);
                        if (ma !== mb) bad = bad + 1;
                    end
            end else begin
                // newest frame odd -> in bandB
                for (y = 0; y < 32; y = y + 1)
                    for (x = 0; x < 799; x = x + 1) begin
                        mb = (bandB[y][x]   === 24'hFFFFFF);
                        ma = (bandA[y][x+1] === 24'hFFFFFF);
                        if (mb !== ma) bad = bad + 1;
                    end
            end
            if (bad == 0) $display("SHIFT-CHECK PASS (after frame %0d)", frame_cnt - 1);
            else begin
                err = err + 1;
                $display("SHIFT-CHECK FAIL bad=%0d (after frame %0d)", bad, frame_cnt - 1);
            end
        end
    endtask

    // ---- PPM dump of newest frame band ----
    integer fd;
    task do_dump;
        input [255:0] fname;
        begin
            fd = $fopen(fname, "w");
            $fdisplay(fd, "P3");
            $fdisplay(fd, "800 32");
            $fdisplay(fd, "255");
            if (frame_cnt[0] == 1'b1) begin
                for (y = 0; y < 32; y = y + 1)
                    for (x = 0; x < 800; x = x + 1)
                        $fdisplay(fd, "%0d %0d %0d", bandA[y][x][23:16], bandA[y][x][15:8], bandA[y][x][7:0]);
            end else begin
                for (y = 0; y < 32; y = y + 1)
                    for (x = 0; x < 800; x = x + 1)
                        $fdisplay(fd, "%0d %0d %0d", bandB[y][x][23:16], bandB[y][x][15:8], bandB[y][x][7:0]);
            end
            $fclose(fd);
        end
    endtask

    // ---- 40 S1 T6: en=0 pass-through checker ----
    reg        t6_started = 1'b0;
    reg        chk_en0    = 1'b0;
    reg [7:0]  t6_fr     = 8'd0;
    integer    en0_err = 0;
    integer    en0_px  = 0;
    always @(posedge clk) begin
        #1;
        if (rst_n && chk_en0) begin
            if (rgb_out !== rgb_d2 || hs_out !== hs_d2 || vs_out !== vs_d2 ||
                de_out !== de_d2 || hpos_out !== hpos_d2 || vpos_out !== vpos_d2) begin
                if (en0_err < 5)
                    $display("T6 MISMATCH t=%0d hpos=%0d vpos=%0d got=%06h exp=%06h",
                             tick, hpos_d2, vpos_d2, rgb_out, rgb_d2);
                en0_err = en0_err + 1;
            end
            if (de_d2) en0_px = en0_px + 1;
        end
    end

    // ---- frame boundary driver ----
    integer cmp_done = 0;
    reg skip_cmp = 1'b0;   // the forced-jump frame must not do the +1px check
    reg [31:0] dbg = 0;
    always @(posedge clk) begin
        if (rst_n && hpos_in == 11'd0 && vpos_in == 11'd0) begin
            if (t6_started && chk_en0) begin
                t6_fr = t6_fr + 8'd1;
                if (t6_fr >= 8'd3) begin
                    chk_en0 = 1'b0;
                    if (en0_err == 0 && en0_px > 0)
                        $display("# T6: en=0 bit-exact over %0d active pixels (all 7 signals)", en0_px);
                    else begin
                        $display("T6 FAIL: en=0 mismatches=%0d active_px=%0d", en0_err, en0_px);
                        err = err + 1;
                    end
                    if (err == 0) $display("TB-OSD ALL PASS");
                    else          $display("TB-OSD FAILED err=%0d", err);
                    $finish;
                end
            end
            if (dbg < 8) begin
                dbg = dbg + 1;
                $display("FRAME-BOUNDARY tick=%0d frame_cnt=%0d offset=%0d", tick, frame_cnt, dut.offset);
            end
            if (skip_cmp) begin
                skip_cmp = 1'b0;
                $display("SKIP-CMP (forced jump frame, base reset)");
            end else if (frame_cnt >= 13 && cmp_done < 4) begin   // after 3 full frames captured
                do_compare;
                cmp_done = cmp_done + 1;
                if (cmp_done == 1) do_dump("out_osd_f3.ppm");
                if (cmp_done == 2) do_dump("out_osd_f4.ppm");
                if (cmp_done == 3) begin
                    do_dump("out_osd_f5.ppm");
                    dut.offset = 32'd1038;  // jump near no-gap wrap (LOOP=1040) for wrap-around test
                    skip_cmp = 1'b1;        // next frame is the jump frame: skip once
                end
                if (cmp_done >= 4 && !t6_started) begin
                    // ---- 40 S1 T6: en=0 must be a bit-exact pixel path ----
                    t6_started = 1'b1;
                    en         = 1'b0;
                    chk_en0    = 1'b1;
                    $display("T6 PHASE START (en=0, 2 frames)");
                end
            end
        end
    end

    initial begin
        rst_n = 0;
        repeat (10) @(posedge clk);
        rst_n = 1;
        #2_000_000_000;
        $display("TB-OSD TIMEOUT err=%0d", err);
        $finish;
    end
endmodule
