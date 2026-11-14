/*********************************************************************
 * tb_audio_band_energy.v -- 40 S1 unit TB for the 80-band analyser with
 * per-window dynamics.  Three independent chains must agree BIT-EXACTLY on
 * every window of every vector (proposal card 5.1 T1/T2/T7):
 *   1. RTL (audio_band_energy, synthesizable subset) -- read back through
 *      its display ram (band_addr -> rd_band/rd_peak), which is also the
 *      path the renderer uses.
 *   2. this TB's behavioural oracle, an integer model written from the spec
 *      text (Goertzel + tilt + global peak reference + contrast gain +
 *      window activity gate).
 *   3. the Python expectation files w80_<name>_{bands,peaks}.hex generated
 *      by _script_logs/gen_spec40_vectors.py from the SAME sample vectors
 *      the 39 TB used (so 39 and 40 are driven by identical PCM).
 *
 * Vectors: MUSIC02 / sine1k / white / silence / sweep (64 windows each) and
 * decay (128 windows = 8 loud + 120 silent).  The 40 decay vector is longer
 * than the 39 one on purpose: DECAY is 3 here and the loud windows reach
 * 255, so a full-scale peak cap needs 255/3 = 85 silent windows before it
 * reaches the baseline -- that is what makes the inherited P1 assertion
 * (SILENT_TAIL: bars AND caps flat at 0) a hard check rather than a
 * hand-wave.  Run decay with -GSILENT_TAIL=8.
 *
 * Strobe spacing is the REAL one: 833 cycles at 40 MHz = 48 kHz.  That is
 * deliberate: the settle (RUN 240 + DYN_A ~162 + DYN_B ~82 = ~485 cycles)
 * has to fit between two strobes, and this TB would fail loudly if it did
 * not (a missed strobe shifts the window and every later window mismatches).
 *********************************************************************/
`timescale 1ns/1ps
module tb_audio_band_energy #(
    parameter SAMPLES = "sine1k_samples.hex",
    parameter BANDS   = "sine1k_bands.hex",
    parameter PEAKS   = "sine1k_peaks.hex",
    parameter NW      = 64,          // windows consumed from the vectors
    parameter SILENT_TAIL = 0        // >0: last N windows must be all 0
);
    localparam N_SAMP = 512;
    localparam NB     = 80;
    localparam STEP   = 833;
    localparam T_SETTLE = 600;       // > RUN + DYN_A + DYN_B (~485)
    localparam T_READ   = 80;        // one cycle per band on the read port

    reg clk = 1'b0;
    always #5 clk = ~clk;            // fast sim clock (cycles are what matter)

    reg rst_n = 1'b0;
    reg en = 1'b0;
    reg strobe = 1'b0;
    reg signed [15:0] sl = 16'sd0, sr = 16'sd0;
    reg [6:0] rd_addr = 7'd0;
    wire [8:0] rd_band, rd_peak;
    wire       dut_live;      // 40 S3: window-activity flag, feeds the ribbon gate

    audio_band_energy u_dut (
        .clk(clk), .rst_n(rst_n), .en(en),
        .samp_strobe(strobe), .samp_l(sl), .samp_r(sr),
        .rd_addr(rd_addr), .rd_band(rd_band), .rd_peak(rd_peak),
        .band_live(dut_live)
    );

    // ---- vectors ----
    reg signed [15:0] smem [0:65535];
    reg [8:0] exp_b [0:128*80-1];
    reg [8:0] exp_p [0:128*80-1];

    // ---- oracle state ----
    reg signed [31:0] oc [0:NB-1];
    reg signed [31:0] os1 [0:NB-1];
    reg signed [31:0] os2 [0:NB-1];
    reg [7:0]  otilt [0:NB-1];
    reg [8:0]  ohr [0:NB-1];     // h_raw of the window being settled
    reg [8:0]  oh  [0:NB-1];     // published bar heights
    reg [8:0]  opk [0:NB-1];     // published peak caps
    reg [8:0]  oref;             // global peak reference (persists)
    reg [15:0] osum;
    reg        olive;
    reg signed [63:0] prod_q, sh_q, nx_q;
    reg signed [31:0] stmp;
    reg [31:0] omul;
    reg [8:0]  omean, oref_dec;
    reg [31:0] a1_q, a2_q, amp_q, nrm_q;
    reg [5:0]  q_q, qm_q;
    reg [8:0]  h_q, pk_q, b_q;
    reg signed [10:0] gd_q;
    reg signed [11:0] gc_q;
    integer    osum_i;

    reg [8:0] rb [0:NB-1];
    reg [8:0] rp [0:NB-1];
    reg [8:0] win_max   [0:NW-1];
    reg [8:0] win_pkmax [0:NW-1];
    reg [8:0] mx_b, mx_p;
    integer   silent_win;
    integer   errors = 0;
    integer   i, k, w;

    function [5:0] msbp; input [31:0] v; integer j; begin
        msbp = 6'd0;
        for (j = 0; j <= 30; j = j + 1)      // last assignment wins -> msb
            if (v[j]) msbp = j[5:0];
        if (v[31]) msbp = 6'd31;
    end endfunction

    initial begin
        silent_win = 0;
        for (k = 0; k < NB; k = k + 1) begin
            os1[k] = 0; os2[k] = 0; opk[k] = 0; oh[k] = 0; ohr[k] = 0;
        end
        oref = 9'd0;
        for (w = 0; w < NW; w = w + 1) begin win_max[w] = 9'd0; win_pkmax[w] = 9'd0; end
        $readmemh(SAMPLES, smem);
        $readmemh(BANDS, exp_b);
        $readmemh(PEAKS, exp_p);
        for (k = 0; k < NB; k = k + 1) ohr[k] = 9'd0;
        oc[ 0] = 32765; oc[ 1] = 32765; oc[ 2] = 32764; oc[ 3] = 32764;
        oc[ 4] = 32763; oc[ 5] = 32763; oc[ 6] = 32762; oc[ 7] = 32761;
        oc[ 8] = 32760; oc[ 9] = 32759; oc[10] = 32757; oc[11] = 32756;
        oc[12] = 32754; oc[13] = 32752; oc[14] = 32750; oc[15] = 32747;
        oc[16] = 32744; oc[17] = 32741; oc[18] = 32737; oc[19] = 32732;
        oc[20] = 32727; oc[21] = 32721; oc[22] = 32714; oc[23] = 32707;
        oc[24] = 32698; oc[25] = 32688; oc[26] = 32676; oc[27] = 32663;
        oc[28] = 32648; oc[29] = 32631; oc[30] = 32611; oc[31] = 32589;
        oc[32] = 32563; oc[33] = 32533; oc[34] = 32500; oc[35] = 32461;
        oc[36] = 32418; oc[37] = 32367; oc[38] = 32310; oc[39] = 32244;
        oc[40] = 32169; oc[41] = 32084; oc[42] = 31986; oc[43] = 31874;
        oc[44] = 31747; oc[45] = 31601; oc[46] = 31434; oc[47] = 31245;
        oc[48] = 31028; oc[49] = 30781; oc[50] = 30499; oc[51] = 30177;
        oc[52] = 29811; oc[53] = 29394; oc[54] = 28919; oc[55] = 28379;
        oc[56] = 27766; oc[57] = 27069; oc[58] = 26280; oc[59] = 25385;
        oc[60] = 24372; oc[61] = 23229; oc[62] = 21941; oc[63] = 20491;
        oc[64] = 18865; oc[65] = 17045; oc[66] = 15016; oc[67] = 12763;
        oc[68] = 10273; oc[69] = 7536; oc[70] = 4546; oc[71] = 1306;
        oc[72] = -2172; oc[73] = -5863; oc[74] = -9725; oc[75] = -13695;
        oc[76] = -17684; oc[77] = -21571; oc[78] = -25201; oc[79] = -28378;
        otilt[ 0] = 0; otilt[ 1] = 1; otilt[ 2] = 3; otilt[ 3] = 4; otilt[ 4] = 6; otilt[ 5] = 7; otilt[ 6] = 9; otilt[ 7] = 10;
        otilt[ 8] = 12; otilt[ 9] = 13; otilt[10] = 15; otilt[11] = 16; otilt[12] = 18; otilt[13] = 19; otilt[14] = 21; otilt[15] = 22;
        otilt[16] = 24; otilt[17] = 25; otilt[18] = 27; otilt[19] = 28; otilt[20] = 30; otilt[21] = 31; otilt[22] = 33; otilt[23] = 34;
        otilt[24] = 36; otilt[25] = 37; otilt[26] = 39; otilt[27] = 40; otilt[28] = 42; otilt[29] = 43; otilt[30] = 45; otilt[31] = 46;
        otilt[32] = 48; otilt[33] = 49; otilt[34] = 51; otilt[35] = 52; otilt[36] = 54; otilt[37] = 55; otilt[38] = 57; otilt[39] = 58;
        otilt[40] = 60; otilt[41] = 61; otilt[42] = 63; otilt[43] = 64; otilt[44] = 66; otilt[45] = 67; otilt[46] = 69; otilt[47] = 70;
        otilt[48] = 72; otilt[49] = 73; otilt[50] = 75; otilt[51] = 76; otilt[52] = 78; otilt[53] = 79; otilt[54] = 81; otilt[55] = 82;
        otilt[56] = 84; otilt[57] = 85; otilt[58] = 87; otilt[59] = 88; otilt[60] = 90; otilt[61] = 91; otilt[62] = 93; otilt[63] = 94;
        otilt[64] = 96; otilt[65] = 97; otilt[66] = 99; otilt[67] = 100; otilt[68] = 102; otilt[69] = 103; otilt[70] = 105; otilt[71] = 106;
        otilt[72] = 108; otilt[73] = 109; otilt[74] = 111; otilt[75] = 112; otilt[76] = 114; otilt[77] = 115; otilt[78] = 117; otilt[79] = 118;
    end

    // ---- oracle: one Goertzel sample step, and (on the last sample of a
    //      window) the full settle + dynamics, exactly per the spec text ----
    task oracle_step; input signed [15:0] m; input last; begin
        for (k = 0; k < NB; k = k + 1) begin
            prod_q = oc[k] * os1[k];
            sh_q   = prod_q >>> 14;
            nx_q   = {{48{m[15]}}, m} + sh_q - {{32{os2[k][31]}}, os2[k]};
            os2[k] = os1[k];
            os1[k] = nx_q[31:0];
        end
        if (last) begin
            olive = 1'b0;
            osum_i = 0;
            for (k = 0; k < NB; k = k + 1) begin
                stmp  = os1[k][31:0];
                a1_q  = stmp[31] ? (~stmp + 1'b1) : stmp;
                stmp  = os2[k][31:0];
                a2_q  = stmp[31] ? (~stmp + 1'b1) : stmp;
                amp_q = (a1_q > a2_q) ? a1_q : a2_q;
                if (amp_q != 32'd0) olive = 1'b1;
                q_q   = msbp(amp_q);
                if (amp_q == 0 || q_q < 6'd12) begin
                    h_q = 9'd0;
                end else begin
                    qm_q  = q_q - 6'd12;
                    nrm_q = amp_q >> (q_q - 6'd4);
                    if (qm_q > 6'd15) h_q = 9'd255;
                    else              h_q = {qm_q[3:0], nrm_q[3:0]};
                end
                ohr[k] = h_q;
                osum_i = osum_i + h_q + otilt[k];
                os1[k] = 0; os2[k] = 0;
            end
            osum     = osum_i[15:0];
            omul     = osum * 16'd820;      // full 25-bit product (LHS widths it)
            omean    = omul[24:16];         // == floor(sum/80)
            oref_dec = (oref == 9'd0) ? 9'd0 : (oref - 9'd1);
            oref     = (omean > oref_dec) ? omean : oref_dec;
            for (k = 0; k < NB; k = k + 1) begin
                if (olive) begin
                    gd_q = $signed({1'b0, ohr[k] + otilt[k]}) - $signed({1'b0, oref});
                    gc_q = (gd_q <<< 1) + 12'sd132;
                    if (gc_q[11])      b_q = 9'd0;
                    else if (gc_q > 12'sd255) b_q = 9'd255;
                    else               b_q = gc_q[8:0];
                end else begin
                    b_q = 9'd0;
                end
                pk_q = (b_q > ((opk[k] >= 9'd3) ? (opk[k] - 9'd3) : 9'd0))
                       ? b_q : ((opk[k] >= 9'd3) ? (opk[k] - 9'd3) : 9'd0);
                oh[k]  = b_q;
                opk[k] = pk_q;
            end
        end
    end endtask

    // ---- stimulus ----
    initial begin
        $display("### TB_AUDIO_BAND_ENERGY(80) start: %s (%0d windows)", SAMPLES, NW);
        repeat (10) @(posedge clk);
        rst_n = 1'b1;
        repeat (5) @(posedge clk);
        en = 1'b1;                  // rising edge -> S_CLR one-shot (80 slots)
        repeat (200) @(posedge clk);

        for (i = 0; i < NW * N_SAMP; i = i + 1) begin
            sl = smem[i];
            sr = smem[i];           // L = R -> (L+R)>>1 == exact mono value
            oracle_step(smem[i], ((i + 1) % N_SAMP) == 0);
            strobe = 1'b1;
            @(posedge clk);
            strobe = 1'b0;
            if (((i + 1) % N_SAMP) == 0) begin
                // let RUN + DYN_A + S_REF + DYN_B finish, then read the
                // display ram the same way the renderer does
                repeat (T_SETTLE) @(posedge clk);
                for (k = 0; k < NB; k = k + 1) begin
                    rd_addr = k[6:0];
                    @(posedge clk);
                    #1;                     // let the BRAM output register settle
                    rb[k] = rd_band;
                    rp[k] = rd_peak;
                end
                repeat (STEP - 1 - T_SETTLE - T_READ) @(posedge clk);
                w = (i + 1) / N_SAMP - 1;
                mx_b = 9'd0; mx_p = 9'd0;
                for (k = 0; k < NB; k = k + 1) begin
                    if (rb[k] > mx_b) mx_b = rb[k];
                    if (rp[k] > mx_p) mx_p = rp[k];
                end
                win_max[w] = mx_b; win_pkmax[w] = mx_p;
                if (SILENT_TAIL > 0 && w >= (NW - SILENT_TAIL)) begin
                    for (k = 0; k < NB; k = k + 1) begin
                        if (rb[k] !== 9'd0) begin
                            $display("ERROR SILENT_TAIL win %0d band %0d: bar=%0d (must be 0)", w, k, rb[k]);
                            errors = errors + 1;
                        end
                        if (rp[k] !== 9'd0) begin
                            $display("ERROR SILENT_TAIL win %0d band %0d: peak=%0d (must be 0)", w, k, rp[k]);
                            errors = errors + 1;
                        end
                    end
                    silent_win = silent_win + 1;
                end
                // 40 S3: the exported activity flag must agree with the oracle
                if (dut_live !== olive) begin
                    $display("ERROR win %0d: band_live=%b oracle=%b", w, dut_live, olive);
                    errors = errors + 1;
                end
                for (k = 0; k < NB; k = k + 1) begin
                    if (rb[k] !== oh[k] || rp[k] !== opk[k]) begin
                        $display("ERROR win %0d band %0d: RTL=%0d/%0d oracle=%0d/%0d", w, k, rb[k], rp[k], oh[k], opk[k]);
                        errors = errors + 1;
                    end
                    if (rb[k] !== exp_b[w*NB+k] || rp[k] !== exp_p[w*NB+k]) begin
                        $display("ERROR win %0d band %0d: RTL=%0d/%0d python=%0d/%0d", w, k, rb[k], rp[k], exp_b[w*NB+k], exp_p[w*NB+k]);
                        errors = errors + 1;
                    end
                end
                if (w < 2 || w >= (NW - 2))
                    $display("# win%0d max bar=%0d max peak=%0d | dut.state=%0d s_cnt=%0d slot=%0d sub=%0d last_win=%b live=%b ref=%0d",
                             w, mx_b, mx_p, u_dut.state, u_dut.s_cnt, u_dut.slot, u_dut.sub, u_dut.last_win, u_dut.win_live, u_dut.ref);
            end else begin
                repeat (STEP - 1) @(posedge clk);   // full strobe-period spacing
            end
        end

        if (SILENT_TAIL > 0) begin
            $display("# SILENT_TAIL=%0d: %0d/%0d tail windows verified flat at 0", SILENT_TAIL, silent_win, SILENT_TAIL);
            if (silent_win != SILENT_TAIL) begin
                $display("ERROR SILENT_TAIL: only %0d of %0d tail windows seen", silent_win, SILENT_TAIL);
                errors = errors + 1;
            end
            $display("# trace (window: max bar / max peak)");
            for (w = 0; w < NW; w = w + 1)
                if ((w % 8) == 0 || w >= (NW - 6))
                    $display("#   win%0d: %3d / %3d", w, win_max[w], win_pkmax[w]);
        end
        if (errors == 0)
            $display("### TB_AUDIO_BAND_ENERGY ALL PASS (%0d windows x 80 bands, 3-chain equal)", NW);
        else
            $display("### TB_AUDIO_BAND_ENERGY FAIL: %0d errors", errors);
        $finish;
    end

    initial begin
        #900_000_000;               // >> 128*512*833 cycles at 10 ns
        $display("### TB_AUDIO_BAND_ENERGY FAIL: TIMEOUT");
        $finish;
    end
endmodule
