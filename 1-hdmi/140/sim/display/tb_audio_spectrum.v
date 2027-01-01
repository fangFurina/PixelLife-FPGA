/*********************************************************************
 * tb_audio_spectrum.v -- 40 S1 unit TB for the chain-tail spectrum overlay.
 *
 * The DUT no longer receives 80+80 band/peak ports: it drives band_addr and
 * reads band_val/peak_val one cycle later, exactly like the analyser's
 * display ram.  This TB models that ram (register the address, register the
 * looked-up value), which is the same contract the real analyser provides.
 *
 * A1 pass-through : SPECTRUM_EN=0 -> out == in with ZERO cycles (all 7
 *                   signals, every cycle).
 * A2 image mode   : EN=1 & mode_audio=0 -> out == in delayed by the SAME 2
 *                   cycles for ALL 7 signals, rgb bit-exact.
 * A3 golden frame : EN=1 & mode_audio=1 -> EVERY active pixel equals an
 *                   independently written golden model (seg=(x*6554)>>16,
 *                   bar 7+3 px, base vpos 599, top vpos 280, hpx=(h*320)>>8,
 *                   2 px cap, alpha 160/235 with the exact div255 blend,
 *                   rainbow table duplicated HERE from color80_case.vh, phase
 *                   +1 every 5th frame).
 * A4 no dark band : in audio mode every pixel that is not a bar or a cap
 *                   must be BIT-EXACT pass-through -- that is the user
 *                   requirement "remove the black band", asserted numerically.
 * A5 silent scene : all-zero band/peak -> the whole region is bit-exact
 *                   pass-through (the 39 baseline rows and dark band are gone).
 * A6 colour       : at least one pixel of each live segment matches the
 *                   blended colour of that segment index (rainbow indexing).
 *********************************************************************/
`timescale 1ns/1ps
module tb_audio_spectrum #(
    parameter SPECTRUM_EN = 1
);
    localparam HMAX = 11'd1056, VMAX = 11'd628;
    localparam [23:0] CAP_RGB = 24'hF0F0F0;
    localparam [7:0]  AL_B = 8'd120, AL_C = 8'd235;   // 40 S2: 160 -> 120

    reg clk = 1'b0;
    always #12 clk = ~clk;              // ~40 MHz

    reg rst_n = 1'b0;
    reg mode_audio = 1'b0;

    reg        hs = 1'b0, vs = 1'b0, de = 1'b0;
    reg [10:0] hpos = 11'd0, vpos = 11'd0;
    reg [23:0] rgb_in = 24'd0;

    reg [8:0] tb_band [0:79];
    reg [8:0] tb_peak [0:79];
    reg [23:0] tb_col  [0:79];

    wire [6:0] band_addr;
    wire [8:0] band_val, peak_val;
    wire        hs_o, vs_o, de_o;
    wire [10:0] hpos_o, vpos_o;
    wire [23:0] rgb_o;

    // ---- display-ram model: address in, value out one cycle later ----
    reg [8:0] rq_b, rq_p;
    always @(posedge clk) begin
        rq_b <= tb_band[band_addr];
        rq_p <= tb_peak[band_addr];
    end
    assign band_val = rq_b;     // exactly one register, like the analyser
    assign peak_val = rq_p;

    audio_spectrum #(.SPECTRUM_EN(SPECTRUM_EN)) dut (
        .clk_pixel(clk), .rst_n(rst_n), .mode_audio(mode_audio),
        .band_addr(band_addr), .band_val(band_val), .peak_val(peak_val),
        .hs_in(hs), .vs_in(vs), .de_in(de), .hpos_in(hpos), .vpos_in(vpos),
        .rgb_in(rgb_in),
        .hs_out(hs_o), .vs_out(vs_o), .de_out(de_o),
        .hpos_out(hpos_o), .vpos_out(vpos_o), .rgb_out(rgb_o)
    );

    // ---- stream generator: 1056x628 total, active 800x600 ----
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            hpos <= 11'd0; vpos <= 11'd0;
        end else if (hpos == 11'd1055) begin
            hpos <= 11'd0;
            vpos <= (vpos == 11'd627) ? 11'd0 : (vpos + 11'd1);
        end else begin
            hpos <= hpos + 11'd1;
        end
    end
    always @* begin
        de  = (hpos < 11'd800) && (vpos < 11'd600);
        hs  = (hpos >= 11'd40) && (hpos < 11'd168);
        vs  = (vpos >= 11'd1)  && (vpos < 11'd5);
        rgb_in = {hpos[7:0], vpos[7:0], 8'h5A};   // dirty everywhere
    end

    // ---- independent phase replica: +1 every 5th frame ----
    reg [6:0] phase_e;
    reg [2:0] vsc_e;
    reg       vsp1, vsp2;

    // ---- expected pipeline (2 cycles) ----
    reg [23:0] rgb_d1, rgb_d2;
    reg [10:0] hpos_d1, hpos_d2, vpos_d1, vpos_d2;
    reg        de_d1, de_d2, hs_d1, hs_d2, vs_d1, vs_d2;
    reg [6:0]  ph_d1, ph_d2;
    always @(posedge clk) begin
        rgb_d1  <= rgb_in;   rgb_d2  <= rgb_d1;
        hpos_d1 <= hpos;     hpos_d2 <= hpos_d1;
        vpos_d1 <= vpos;     vpos_d2 <= vpos_d1;
        de_d1   <= de;       de_d2   <= de_d1;
        hs_d1   <= hs;       hs_d2   <= hs_d1;
        vs_d1   <= vs;       vs_d2   <= vs_d1;
        ph_d1   <= phase_e;  ph_d2   <= ph_d1;
    end

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin vsp1<=1'b0; vsp2<=1'b0; vsc_e<=3'd0; phase_e<=7'd0; end
        else begin
            vsp1 <= vs; vsp2 <= vsp1;
            if (vsp1 & ~vsp2) begin
                if (vsc_e == 3'd4) begin vsc_e <= 3'd0;
                    phase_e <= (phase_e == 7'd79) ? 7'd0 : (phase_e + 7'd1); end
                else vsc_e <= vsc_e + 3'd1;
            end
        end
    end

    // ---- golden model ----
    wire [22:0] seg_big_e = hpos_d2 * 15'd6554;
    wire [6:0]  seg_e = (seg_big_e[22:16] > 7'd79) ? 7'd79 : seg_big_e[22:16];
    wire [10:0] sx10_e = ({4'd0, seg_e} << 3) + ({4'd0, seg_e} << 1);
    wire [10:0] o_e    = hpos_d2 - sx10_e;
    wire        onbar_e = (o_e < 11'd7);
    wire [10:0] grow_e  = 11'd599 - vpos_d2;
    wire        region_e = de_d2 && (vpos_d2 >= 11'd280) && (vpos_d2 <= 11'd599);
    wire [17:0] hpb_e = tb_band[seg_e] * 9'd320;
    wire [17:0] ppb_e = tb_peak[seg_e] * 9'd320;
    wire [8:0]  hpx_e = hpb_e[16:8];
    wire [8:0]  ppx_e = ppb_e[16:8];
    wire [8:0]  caplo_e = (ppx_e >= 9'd2) ? (ppx_e - 9'd2) : 9'd0;
    wire        inbar_e = onbar_e && (grow_e[8:0] < hpx_e);
    wire        incap_e = (ppx_e != 9'd0) && (grow_e[8:0] >= caplo_e) && (grow_e[8:0] < ppx_e);
    wire        draw_e  = region_e && (inbar_e || incap_e);
    wire [7:0]  ridx_e = (({1'b0, seg_e} + {1'b0, ph_d2}) >= 8'd80)
                         ? ({1'b0, seg_e} + {1'b0, ph_d2} - 8'd80)
                         : ({1'b0, seg_e} + {1'b0, ph_d2});
    wire [23:0] fg_e = incap_e ? CAP_RGB : tb_col[ridx_e];
    wire [7:0]  al_e = incap_e ? AL_C : AL_B;
    wire [15:0] fa_r = {8'd0, fg_e[23:16]} * {8'd0, al_e};
    wire [15:0] fa_g = {8'd0, fg_e[15:8]}  * {8'd0, al_e};
    wire [15:0] fa_b = {8'd0, fg_e[7:0]}   * {8'd0, al_e};
    wire [15:0] iw_e = 16'd255 - {8'd0, al_e};
    wire [15:0] sr_e = fa_r + {8'd0, rgb_d2[23:16]} * iw_e;
    wire [15:0] sg_e = fa_g + {8'd0, rgb_d2[15:8]}  * iw_e;
    wire [15:0] sb_e = fa_b + {8'd0, rgb_d2[7:0]}   * iw_e;
    // The golden uses a DIFFERENT expression from the RTL on purpose: integer
    // division by 255 instead of the (x+1+(x>>8))>>8 trick.  Writing the same
    // expression here is how the mis-sized concatenation bug slipped through
    // the first time (an error that cancels an error still passes).
    wire [7:0] bl_er = (({8'd0, fg_e[23:16]} * {8'd0, al_e}) + ({8'd0, rgb_d2[23:16]} * iw_e)) / 255;
    wire [7:0] bl_eg = (({8'd0, fg_e[15:8]} * {8'd0, al_e}) + ({8'd0, rgb_d2[15:8]} * iw_e)) / 255;
    wire [7:0] bl_eb = (({8'd0, fg_e[7:0]}  * {8'd0, al_e}) + ({8'd0, rgb_d2[7:0]}  * iw_e)) / 255;
    wire [23:0] bl_e = {bl_er, bl_eg, bl_eb};
    wire [23:0] exp_rgb = mode_audio ? (draw_e ? bl_e : rgb_d2) : rgb_d2;

    // ---- frame capture + PPM dump (evidence you can LOOK at) ----
    reg [23:0] frm [0:479999];
    always @(posedge clk) if (de_o) frm[vpos_o * 800 + hpos_o] <= rgb_o;
    integer fdx, fy, fx;
    task dump_frame;
        input [255:0] nm;
        begin
            fdx = $fopen(nm, "wb");
            $fwrite(fdx, "P6\n800 600\n255\n");
            for (fy = 0; fy < 600; fy = fy + 1)
                for (fx = 0; fx < 800; fx = fx + 1) begin
                    $fwrite(fdx, "%c", frm[fy * 800 + fx][23:16]);
                    $fwrite(fdx, "%c", frm[fy * 800 + fx][15:8]);
                    $fwrite(fdx, "%c", frm[fy * 800 + fx][7:0]);
                end
            $fclose(fdx);
            $display("# dumped frame -> %0s", nm);
        end
    endtask

`ifndef SPECTRUM_FOLDED
    // (compiled out for the EN=0 build: g_full does not exist there and vopt
    //  resolves hierarchical paths at elaboration time)
    // ---- one-shot colour debug: what does the RTL actually index? ----
    reg dbg_done = 1'b0;
    always @(posedge clk) begin
        if (SPECTRUM_EN != 0 && !dbg_done && mode_audio && de &&
            (vpos == 11'd298) && ((hpos % 11'd50) == 11'd0)) begin
            $display("# DBG hpos=%0d seg_q=%0d phase=%0d rsum=%0d ridx=%0d rbar=%06h",
                     hpos, dut.g_full.seg_q, dut.g_full.phase, dut.g_full.rsum, dut.g_full.ridx, dut.g_full.rbar);
            if (hpos == 11'd750) dbg_done <= 1'b1;
        end
    end

    // ---- targeted blend probe: print every internal term for one bar pixel ----
    integer dbg2 = 0;
    always @(posedge clk) begin
        if (SPECTRUM_EN != 0 && dbg2 < 3 && mode_audio && de_o &&
            (hpos_o == 11'd163) && (vpos_o == 11'd595)) begin
            dbg2 = dbg2 + 1;
            $display("# BLEND hpos_o=%0d vpos_o=%0d draw=%b in_bar=%b in_cap=%b onbar=%b grow=%0d hpx=%0d ppx=%0d",
                     hpos_o, vpos_o, dut.g_full.draw_w, dut.g_full.in_bar, dut.g_full.in_cap,
                     dut.g_full.onbar_p1, dut.g_full.grow_r, dut.g_full.hpx, dut.g_full.ppx);
            $display("#       rgb_p1=%06h sel_fg=%06h sel_a=%0d fa=(%0d,%0d,%0d) fb=(%0d,%0d,%0d) srgb=(%0d,%0d,%0d) sel_c=%06h mix=%06h out=%06h",
                     dut.g_full.rgb_p1, dut.g_full.sel_fg, dut.g_full.sel_a,
                     dut.g_full.fa_r, dut.g_full.fa_g, dut.g_full.fa_b,
                     dut.g_full.fb_r, dut.g_full.fb_g, dut.g_full.fb_b,
                     dut.g_full.sr, dut.g_full.sg, dut.g_full.sb,
                     dut.g_full.sel_c, dut.g_full.mix_c, rgb_o);
        end
    end

`endif

    integer tick = 0;
    always @(posedge clk) tick = tick + 1;
    // Changing the test pattern or mode_audio takes a couple of cycles to
    // reach the output, so the cycle-by-cycle compare is gated off around
    // every transition (otherwise the TB would flag its own stimulus).
    reg cmp_en = 1'b0;

    integer errors = 0;
    integer bar_px, cap_px, region_px, region_pass, sub_px, sub_pass;
    reg [7:0] seg_hit [0:79];
    integer i, k;

    // ---- cycle-by-cycle compare ----
    always @(posedge clk) begin
        #1;
        if (rst_n && cmp_en && (tick > 100)) begin
            if (SPECTRUM_EN == 0) begin
                if (rgb_o !== rgb_in || hs_o !== hs || vs_o !== vs ||
                    de_o !== de || hpos_o !== hpos || vpos_o !== vpos) begin
                    if (errors < 10)
                        $display("A1 EN=0 mismatch t=%0d hpos=%0d got=%06h exp=%06h", tick, hpos, rgb_o, rgb_in);
                    errors = errors + 1;
                end
            end else begin
                if (rgb_o !== exp_rgb || hs_o !== hs_d2 || vs_o !== vs_d2 ||
                    de_o !== de_d2 || hpos_o !== hpos_d2 || vpos_o !== vpos_d2) begin
                    if (errors < 10)
                        $display("A2/A3 mismatch t=%0d hpos=%0d vpos=%0d mode=%b got=%06h exp=%06h",
                                 tick, hpos_d2, vpos_d2, mode_audio, rgb_o, exp_rgb);
                    errors = errors + 1;
                end
                if (mode_audio && region_e) begin
                    region_px = region_px + 1;
                    if (!draw_e) begin
                        if (rgb_o === rgb_d2) region_pass = region_pass + 1;
                        if (vpos_d2 >= 11'd552) begin
                            sub_px = sub_px + 1;
                            if (rgb_o === rgb_d2) sub_pass = sub_pass + 1;
                        end
                    end else begin
                        if (incap_e) cap_px = cap_px + 1; else bar_px = bar_px + 1;
                        if (inbar_e && rgb_o === bl_e) seg_hit[seg_e] = 8'd1;
                    end
                end
            end
        end
    end

    integer live_seg, hit_seg;
    initial begin
        bar_px = 0; cap_px = 0; region_px = 0; region_pass = 0;
        sub_px = 0; sub_pass = 0;
        for (k = 0; k < 80; k = k + 1) seg_hit[k] = 8'd0;
        for (k = 0; k < 80; k = k + 1) begin tb_band[k] = 9'd0; tb_peak[k] = 9'd0; end
        tb_col[ 0] = 24'hF04242; tb_col[ 1] = 24'hF04F42; tb_col[ 2] = 24'hF05C42; tb_col[ 3] = 24'hF06942;
        tb_col[ 4] = 24'hF07642; tb_col[ 5] = 24'hF08342; tb_col[ 6] = 24'hF09042; tb_col[ 7] = 24'hF09D42;
        tb_col[ 8] = 24'hF0AA42; tb_col[ 9] = 24'hF0B742; tb_col[10] = 24'hF0C442; tb_col[11] = 24'hF0D142;
        tb_col[12] = 24'hF0DE42; tb_col[13] = 24'hF0EB42; tb_col[14] = 24'hE7F042; tb_col[15] = 24'hDAF042;
        tb_col[16] = 24'hCDF042; tb_col[17] = 24'hC0F042; tb_col[18] = 24'hB3F042; tb_col[19] = 24'hA6F042;
        tb_col[20] = 24'h99F042; tb_col[21] = 24'h8CF042; tb_col[22] = 24'h7FF042; tb_col[23] = 24'h72F042;
        tb_col[24] = 24'h65F042; tb_col[25] = 24'h58F042; tb_col[26] = 24'h4BF042; tb_col[27] = 24'h42F047;
        tb_col[28] = 24'h42F054; tb_col[29] = 24'h42F061; tb_col[30] = 24'h42F06E; tb_col[31] = 24'h42F07B;
        tb_col[32] = 24'h42F088; tb_col[33] = 24'h42F095; tb_col[34] = 24'h42F0A2; tb_col[35] = 24'h42F0AF;
        tb_col[36] = 24'h42F0BC; tb_col[37] = 24'h42F0C9; tb_col[38] = 24'h42F0D6; tb_col[39] = 24'h42F0E3;
        tb_col[40] = 24'h42F0F0; tb_col[41] = 24'h42E3F0; tb_col[42] = 24'h42D6F0; tb_col[43] = 24'h42C9F0;
        tb_col[44] = 24'h42BCF0; tb_col[45] = 24'h42AFF0; tb_col[46] = 24'h42A2F0; tb_col[47] = 24'h4295F0;
        tb_col[48] = 24'h4288F0; tb_col[49] = 24'h427BF0; tb_col[50] = 24'h426EF0; tb_col[51] = 24'h4261F0;
        tb_col[52] = 24'h4254F0; tb_col[53] = 24'h4247F0; tb_col[54] = 24'h4B42F0; tb_col[55] = 24'h5842F0;
        tb_col[56] = 24'h6542F0; tb_col[57] = 24'h7242F0; tb_col[58] = 24'h7F42F0; tb_col[59] = 24'h8C42F0;
        tb_col[60] = 24'h9942F0; tb_col[61] = 24'hA642F0; tb_col[62] = 24'hB342F0; tb_col[63] = 24'hC042F0;
        tb_col[64] = 24'hCD42F0; tb_col[65] = 24'hDA42F0; tb_col[66] = 24'hE742F0; tb_col[67] = 24'hF042EB;
        tb_col[68] = 24'hF042DE; tb_col[69] = 24'hF042D1; tb_col[70] = 24'hF042C4; tb_col[71] = 24'hF042B7;
        tb_col[72] = 24'hF042AA; tb_col[73] = 24'hF0429D; tb_col[74] = 24'hF04290; tb_col[75] = 24'hF04283;
        tb_col[76] = 24'hF04276; tb_col[77] = 24'hF04269; tb_col[78] = 24'hF0425C; tb_col[79] = 24'hF0424F;
        $display("### TB_AUDIO_SPECTRUM(40) start: SPECTRUM_EN=%0d", SPECTRUM_EN);
        rst_n = 1'b0; mode_audio = 1'b0;
        repeat (10) @(posedge clk);
        rst_n = 1'b1;
        repeat (200) @(posedge clk);

        // ---------------- phase 1: image mode, 3 frames ----------------
        mode_audio = 1'b0;
        repeat (10) @(posedge clk);
        cmp_en = 1'b1;
        repeat (3 * VMAX * HMAX) @(posedge clk);
        if (SPECTRUM_EN != 0) dump_frame("out_spec40_image.ppm");

        // ---------------- phase 2: audio mode, band pattern ----------------
        cmp_en = 1'b0;
        for (k = 0; k < 80; k = k + 1) begin
            tb_band[k] = ((k * 37) % 200);
            tb_peak[k] = ((k * 37) % 200) + 40;
        end
        mode_audio = 1'b1;
        repeat (20) @(posedge clk);
        cmp_en = 1'b1;
        repeat (3 * VMAX * HMAX) @(posedge clk);
        if (SPECTRUM_EN != 0) dump_frame("out_spec40_audio.ppm");

        // ---------------- phase 3: silent scene ----------------
        cmp_en = 1'b0;
        for (k = 0; k < 80; k = k + 1) begin tb_band[k] = 9'd0; tb_peak[k] = 9'd0; end
        repeat (20) @(posedge clk);
        region_px = 0; region_pass = 0;
        cmp_en = 1'b1;
        repeat (2 * VMAX * HMAX) @(posedge clk);

        // ---------------- verdict ----------------
        if (SPECTRUM_EN == 0) begin
            $display("# A1: SPECTRUM_EN=0 folded to 0-cycle pass-through (checked every cycle)");
        end else begin
            $display("# A3: region px=%0d bar px=%0d cap px=%0d", region_px, bar_px, cap_px);
            if (bar_px == 0) begin
                $display("ERROR A3: no bar pixels observed");
                errors = errors + 1;
            end
            if (cap_px == 0) begin
                $display("ERROR A3: no peak-cap pixels observed");
                errors = errors + 1;
            end
            $display("# A5: silent region px=%0d bit-exact pass-through=%0d", region_px, region_pass);
            if (region_px == 0 || region_pass != region_px) begin
                $display("ERROR A5: silent scene is not bit-exact pass-through");
                errors = errors + 1;
            end
        end
        live_seg = 0; hit_seg = 0;
        for (k = 0; k < 80; k = k + 1) begin
            if ((((k * 37) % 200) * 320) >> 8 > 0) begin
                live_seg = live_seg + 1;
                if (seg_hit[k] != 8'd0) hit_seg = hit_seg + 1;
            end
        end
        $display("# A6: rainbow segments with a matching bar pixel: %0d/%0d", hit_seg, live_seg);
        if (SPECTRUM_EN != 0 && hit_seg != live_seg) begin
            $display("ERROR A6: %0d segments had no colour-matching pixel", live_seg - hit_seg);
            errors = errors + 1;
        end
        if (SPECTRUM_EN != 0) begin
            $display("# A4/A5c: subtitle strip px=%0d bit-exact=%0d (no dark band anymore)", sub_px, sub_pass);
        end

        if (errors == 0)
            $display("### TB_AUDIO_SPECTRUM ALL PASS (A1/A2/A3/A4/A5/A6)");
        else
            $display("### TB_AUDIO_SPECTRUM FAIL: %0d errors", errors);
        $finish;
    end

    initial begin
        #600_000_000;
        $display("### TB_AUDIO_SPECTRUM FAIL: TIMEOUT");
        $finish;
    end
endmodule
