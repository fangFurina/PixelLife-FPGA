/*********************************************************************
 * audio_band_energy.v -- 40 S1: 80-band fixed-point Goertzel analyser
 * with per-window dynamics and a RAM read-out for the renderer.
 *
 * Same recursion and same pseudo-log height as the 39 version.  New in 40:
 *   1. 32 -> 80 log-spaced bands (100 Hz .. 20 kHz, Q14 coefficients).
 *   2. band/peak no longer leave the module as 80+80 ports.  They are
 *      written into an 80x18 display RAM whose read port is driven by the
 *      renderer (rd_addr -> rd_band/rd_peak, 1-cycle registered read).
 *      This deletes the per-segment case mux that S0 measured at ~280 LUT
 *      for 80 bands (probe report) and replaces it with ~0 LUT.
 *   3. Per-window dynamics -- the visual core of 40:
 *        g_k  = h_k + TILT_k                        (tilt ROM, 0..118)
 *        sum  = SIGMA g_k
 *        mean = (sum * 820) >> 16                   (== floor(sum/80))
 *        ref  = max(mean, ref - 1)                  (global peak reference)
 *        b_k  = clamp((g_k - ref)*2 + 132, 0, 255)  (contrast gain + head)
 *        p_k  = max(b_k, p_k - 3)                   (peak hold, slow decay)
 *      Tilt cancels the measured -9.7 dB/octave music tilt, the global
 *      reference kills the always-falling-left-to-right look and the x2
 *      gain restores the contrast.  All four numbers are the S1 frozen
 *      preview values (GAIN 1.984 -> 2, HEAD 131.9 -> 132,
 *      tilt_fix 0.6 * 25.76 h/oct, peak_decay 3).
 *   4. Two passes per window: pass A reads s1/s2, computes h and g,
 *      accumulates the sum, clears the state pair and stores g; ref is
 *      then resolved; pass B rebuilds b_k/p_k from the stored g and writes
 *      the display RAM.  Both passes are pipelined, so a window costs
 *      RUN 80x3 = 240 + DYN_A ~162 + DYN_B ~82 = ~490 cycles out of the
 *      833 cycles between two 48 kHz sample strobes.
 *
 * TD 6.2.1 discipline (unchanged from 39): no array ports; every array is
 * written/read through the scale_line_ram template (`ram_style = bram`,
 * write and read in separate clocked blocks); one multiplier instance; all
 * address arithmetic full width; no generate, no function inside generate.
 *
 * en = mode_audio (video-domain 2FF sync in top.v).  en=0 freezes the FSM;
 * a rising edge runs S_CLR once to wipe s1/s2, g, pk and the display RAM so
 * no stale energy from the previous session can leak into the next one.
 *********************************************************************/
`default_nettype none
module audio_band_energy #(
    parameter integer N_SAMP = 512,
    parameter integer DECAY  = 3      // peak-hold fall per window
) (
    input  wire                clk,
    input  wire                rst_n,
    input  wire                en,            // = mode_audio (quasi-static)
    input  wire                samp_strobe,    // 48 kHz sample beat
    input  wire signed [15:0]  samp_l,
    input  wire signed [15:0]  samp_r,
    // ---- renderer read port: segment index -> {peak, band}, 1 cycle ----
    input  wire [6:0]          rd_addr,
    output reg  [8:0]          rd_band,
    output reg  [8:0]          rd_peak,
    // 40 S3: the same window-activity flag the dynamics use, exported so the
    // waveform layer can hide itself exactly when the bars do (the user's
    // "no music -> the ribbon must disappear too" requirement).
    output wire                band_live
);
    localparam [6:0] LAST_SLOT = 7'd79;
    localparam [8:0] S_LAST    = 9'd511;      // N_SAMP - 1 (N_SAMP = 512)
    localparam [8:0] DEC_W     = DECAY;       // sized copy of the parameter
                                              // (bit-selecting a parameter
                                              //  makes TD elaborate coredump)

    localparam [2:0] S_WAIT = 3'd0,
                     S_RUN  = 3'd1,
                     S_DYNA = 3'd2,
                     S_REF  = 3'd3,
                     S_DYNB = 3'd4,
                     S_CLR  = 3'd5;

    // ---------------------------------------------------------------- regs
    reg [2:0]  state, sub;
    reg [8:0]  s_cnt;
    reg        last_win, en_d;
    reg [6:0]  slot;
    wire [6:0] slot_nxt = (slot == LAST_SLOT) ? 7'd0 : (slot + 7'd1);

    reg signed [15:0]  x_hold;
    reg signed [31:0]  s1_q, s2_q;
    reg        ram_we;
    reg [6:0]  ram_waddr, ram_raddr;
    reg signed [31:0] ram_wdata, ram_wdata_s2;

    // pass-A scratch: g_k written here, read back by pass B
    reg        gwe;
    reg [6:0]  gwa, gra;
    reg [8:0]  gwd;
    reg [8:0]  g_q;

    // pass-B working peak (separate ram: pass B needs a read AND a write
    // port while the renderer owns the display ram's read port)
    reg        pkwe;
    reg [6:0]  pkwa, pra;
    reg [8:0]  pkwd, pk_q;

    // display copy for the renderer: {peak, band}
    reg        dwe;
    reg [6:0]  dwa;
    reg [17:0] dwd;

    reg signed [31:0] amp_q;
    reg [15:0] gsum;
    reg [8:0]  ref;
    // Window activity gate (40 addition, see the pass-B comment below).
    // Tilt is a CONSTANT per-band offset, so a window with no energy at all
    // would still map to a static rainbow RAMP; this is the window-level twin
    // of the per-band "amp == 0 -> h = 0" rule inherited from 39.
    reg        win_live;
    assign band_live = win_live;

    (* ram_style = "bram" *) reg [31:0] s1_mem [0:79];
    (* ram_style = "bram" *) reg [31:0] s2_mem [0:79];
    (* ram_style = "bram" *) reg [8:0]  g_mem  [0:79];
    (* ram_style = "bram" *) reg [8:0]  pk_mem [0:79];
    (* ram_style = "bram" *) reg [17:0] disp_mem [0:79];

    always @(posedge clk) if (ram_we) s1_mem[ram_waddr] <= ram_wdata;
    always @(posedge clk) if (ram_we) s2_mem[ram_waddr] <= ram_wdata_s2;
    always @(posedge clk) if (gwe)  g_mem [gwa] <= gwd;
    always @(posedge clk) if (pkwe) pk_mem[pkwa] <= pkwd;
    always @(posedge clk) if (dwe)  disp_mem[dwa] <= dwd;

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) s1_q <= 32'sd0; else s1_q <= s1_mem[ram_raddr];
    end
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) s2_q <= 32'sd0; else s2_q <= s2_mem[ram_raddr];
    end
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) g_q <= 9'd0; else g_q <= g_mem[gra];
    end
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) pk_q <= 9'd0; else pk_q <= pk_mem[pra];
    end
    // renderer read port (fully independent of the analyser FSM)
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            rd_band <= 9'd0;
            rd_peak <= 9'd0;
        end else begin
            rd_band <= disp_mem[rd_addr][8:0];
            rd_peak <= disp_mem[rd_addr][17:9];
        end
    end

    // ---------------------------------------------------- constant roms
    reg signed [15:0] c_rom;                  // Q14 2*cos(2*pi*f_k/fs)
    always @* begin
        case (slot)
            7'd00: c_rom = 16'sd32765;
            7'd01: c_rom = 16'sd32765;
            7'd02: c_rom = 16'sd32764;
            7'd03: c_rom = 16'sd32764;
            7'd04: c_rom = 16'sd32763;
            7'd05: c_rom = 16'sd32763;
            7'd06: c_rom = 16'sd32762;
            7'd07: c_rom = 16'sd32761;
            7'd08: c_rom = 16'sd32760;
            7'd09: c_rom = 16'sd32759;
            7'd10: c_rom = 16'sd32757;
            7'd11: c_rom = 16'sd32756;
            7'd12: c_rom = 16'sd32754;
            7'd13: c_rom = 16'sd32752;
            7'd14: c_rom = 16'sd32750;
            7'd15: c_rom = 16'sd32747;
            7'd16: c_rom = 16'sd32744;
            7'd17: c_rom = 16'sd32741;
            7'd18: c_rom = 16'sd32737;
            7'd19: c_rom = 16'sd32732;
            7'd20: c_rom = 16'sd32727;
            7'd21: c_rom = 16'sd32721;
            7'd22: c_rom = 16'sd32714;
            7'd23: c_rom = 16'sd32707;
            7'd24: c_rom = 16'sd32698;
            7'd25: c_rom = 16'sd32688;
            7'd26: c_rom = 16'sd32676;
            7'd27: c_rom = 16'sd32663;
            7'd28: c_rom = 16'sd32648;
            7'd29: c_rom = 16'sd32631;
            7'd30: c_rom = 16'sd32611;
            7'd31: c_rom = 16'sd32589;
            7'd32: c_rom = 16'sd32563;
            7'd33: c_rom = 16'sd32533;
            7'd34: c_rom = 16'sd32500;
            7'd35: c_rom = 16'sd32461;
            7'd36: c_rom = 16'sd32418;
            7'd37: c_rom = 16'sd32367;
            7'd38: c_rom = 16'sd32310;
            7'd39: c_rom = 16'sd32244;
            7'd40: c_rom = 16'sd32169;
            7'd41: c_rom = 16'sd32084;
            7'd42: c_rom = 16'sd31986;
            7'd43: c_rom = 16'sd31874;
            7'd44: c_rom = 16'sd31747;
            7'd45: c_rom = 16'sd31601;
            7'd46: c_rom = 16'sd31434;
            7'd47: c_rom = 16'sd31245;
            7'd48: c_rom = 16'sd31028;
            7'd49: c_rom = 16'sd30781;
            7'd50: c_rom = 16'sd30499;
            7'd51: c_rom = 16'sd30177;
            7'd52: c_rom = 16'sd29811;
            7'd53: c_rom = 16'sd29394;
            7'd54: c_rom = 16'sd28919;
            7'd55: c_rom = 16'sd28379;
            7'd56: c_rom = 16'sd27766;
            7'd57: c_rom = 16'sd27069;
            7'd58: c_rom = 16'sd26280;
            7'd59: c_rom = 16'sd25385;
            7'd60: c_rom = 16'sd24372;
            7'd61: c_rom = 16'sd23229;
            7'd62: c_rom = 16'sd21941;
            7'd63: c_rom = 16'sd20491;
            7'd64: c_rom = 16'sd18865;
            7'd65: c_rom = 16'sd17045;
            7'd66: c_rom = 16'sd15016;
            7'd67: c_rom = 16'sd12763;
            7'd68: c_rom = 16'sd10273;
            7'd69: c_rom = 16'sd7536;
            7'd70: c_rom = 16'sd4546;
            7'd71: c_rom = 16'sd1306;
            7'd72: c_rom = -16'sd2172;
            7'd73: c_rom = -16'sd5863;
            7'd74: c_rom = -16'sd9725;
            7'd75: c_rom = -16'sd13695;
            7'd76: c_rom = -16'sd17684;
            7'd77: c_rom = -16'sd21571;
            7'd78: c_rom = -16'sd25201;
            7'd79: c_rom = -16'sd28378;
            default: c_rom = -16'sd28378;
        endcase
    end

    reg [7:0] tilt_w;                         // tilt compensation, h units
    always @* begin
        case (slot)
            7'd00: tilt_w = 8'd0;
            7'd01: tilt_w = 8'd1;
            7'd02: tilt_w = 8'd3;
            7'd03: tilt_w = 8'd4;
            7'd04: tilt_w = 8'd6;
            7'd05: tilt_w = 8'd7;
            7'd06: tilt_w = 8'd9;
            7'd07: tilt_w = 8'd10;
            7'd08: tilt_w = 8'd12;
            7'd09: tilt_w = 8'd13;
            7'd10: tilt_w = 8'd15;
            7'd11: tilt_w = 8'd16;
            7'd12: tilt_w = 8'd18;
            7'd13: tilt_w = 8'd19;
            7'd14: tilt_w = 8'd21;
            7'd15: tilt_w = 8'd22;
            7'd16: tilt_w = 8'd24;
            7'd17: tilt_w = 8'd25;
            7'd18: tilt_w = 8'd27;
            7'd19: tilt_w = 8'd28;
            7'd20: tilt_w = 8'd30;
            7'd21: tilt_w = 8'd31;
            7'd22: tilt_w = 8'd33;
            7'd23: tilt_w = 8'd34;
            7'd24: tilt_w = 8'd36;
            7'd25: tilt_w = 8'd37;
            7'd26: tilt_w = 8'd39;
            7'd27: tilt_w = 8'd40;
            7'd28: tilt_w = 8'd42;
            7'd29: tilt_w = 8'd43;
            7'd30: tilt_w = 8'd45;
            7'd31: tilt_w = 8'd46;
            7'd32: tilt_w = 8'd48;
            7'd33: tilt_w = 8'd49;
            7'd34: tilt_w = 8'd51;
            7'd35: tilt_w = 8'd52;
            7'd36: tilt_w = 8'd54;
            7'd37: tilt_w = 8'd55;
            7'd38: tilt_w = 8'd57;
            7'd39: tilt_w = 8'd58;
            7'd40: tilt_w = 8'd60;
            7'd41: tilt_w = 8'd61;
            7'd42: tilt_w = 8'd63;
            7'd43: tilt_w = 8'd64;
            7'd44: tilt_w = 8'd66;
            7'd45: tilt_w = 8'd67;
            7'd46: tilt_w = 8'd69;
            7'd47: tilt_w = 8'd70;
            7'd48: tilt_w = 8'd72;
            7'd49: tilt_w = 8'd73;
            7'd50: tilt_w = 8'd75;
            7'd51: tilt_w = 8'd76;
            7'd52: tilt_w = 8'd78;
            7'd53: tilt_w = 8'd79;
            7'd54: tilt_w = 8'd81;
            7'd55: tilt_w = 8'd82;
            7'd56: tilt_w = 8'd84;
            7'd57: tilt_w = 8'd85;
            7'd58: tilt_w = 8'd87;
            7'd59: tilt_w = 8'd88;
            7'd60: tilt_w = 8'd90;
            7'd61: tilt_w = 8'd91;
            7'd62: tilt_w = 8'd93;
            7'd63: tilt_w = 8'd94;
            7'd64: tilt_w = 8'd96;
            7'd65: tilt_w = 8'd97;
            7'd66: tilt_w = 8'd99;
            7'd67: tilt_w = 8'd100;
            7'd68: tilt_w = 8'd102;
            7'd69: tilt_w = 8'd103;
            7'd70: tilt_w = 8'd105;
            7'd71: tilt_w = 8'd106;
            7'd72: tilt_w = 8'd108;
            7'd73: tilt_w = 8'd109;
            7'd74: tilt_w = 8'd111;
            7'd75: tilt_w = 8'd112;
            7'd76: tilt_w = 8'd114;
            7'd77: tilt_w = 8'd115;
            7'd78: tilt_w = 8'd117;
            7'd79: tilt_w = 8'd118;
            default: tilt_w = 8'd118;
        endcase
    end

    // ---------------------------------------------------- datapaths
    // Goertzel recursion (RUN): s0 = x + ((c*s1)>>14) - s2
    wire signed [47:0] prod    = c_rom * s1_q;
    wire signed [47:0] s_shift = prod >>> 14;
    wire signed [47:0] x_ext   = {{32{x_hold[15]}}, x_hold};
    wire signed [47:0] s2_ext  = {{16{s2_q[31]}}, s2_q};
    wire signed [47:0] s_next  = x_ext + s_shift - s2_ext;

    // pass A: |s1|,|s2| -> max -> pseudo-log height (39 datapath, verbatim)
    wire [31:0] a1 = s1_q[31] ? (~s1_q + 1'b1) : s1_q;
    wire [31:0] a2 = s2_q[31] ? (~s2_q + 1'b1) : s2_q;
    wire [31:0] amp_mx = (a1 > a2) ? a1 : a2;

    reg  [5:0]  q_msb;
    reg  [31:0] norm_w;
    reg  [8:0]  h_w;
    wire [4:0]  sh_w = q_msb[4:0] - 5'd4;
    wire [5:0]  qm6  = q_msb - 6'd12;
    always @* begin
        q_msb = 6'd0;
        if (amp_q[31]) q_msb = 6'd31; else
        if (amp_q[30]) q_msb = 6'd30; else
        if (amp_q[29]) q_msb = 6'd29; else
        if (amp_q[28]) q_msb = 6'd28; else
        if (amp_q[27]) q_msb = 6'd27; else
        if (amp_q[26]) q_msb = 6'd26; else
        if (amp_q[25]) q_msb = 6'd25; else
        if (amp_q[24]) q_msb = 6'd24; else
        if (amp_q[23]) q_msb = 6'd23; else
        if (amp_q[22]) q_msb = 6'd22; else
        if (amp_q[21]) q_msb = 6'd21; else
        if (amp_q[20]) q_msb = 6'd20; else
        if (amp_q[19]) q_msb = 6'd19; else
        if (amp_q[18]) q_msb = 6'd18; else
        if (amp_q[17]) q_msb = 6'd17; else
        if (amp_q[16]) q_msb = 6'd16; else
        if (amp_q[15]) q_msb = 6'd15; else
        if (amp_q[14]) q_msb = 6'd14; else
        if (amp_q[13]) q_msb = 6'd13; else
        if (amp_q[12]) q_msb = 6'd12; else
        if (amp_q[11]) q_msb = 6'd11; else
        if (amp_q[10]) q_msb = 6'd10; else
        if (amp_q[9]) q_msb = 6'd9; else
        if (amp_q[8]) q_msb = 6'd8; else
        if (amp_q[7]) q_msb = 6'd7; else
        if (amp_q[6]) q_msb = 6'd6; else
        if (amp_q[5]) q_msb = 6'd5; else
        if (amp_q[4]) q_msb = 6'd4; else
        if (amp_q[3]) q_msb = 6'd3; else
        if (amp_q[2]) q_msb = 6'd2; else
        if (amp_q[1]) q_msb = 6'd1; else
        if (amp_q[0])  q_msb = 6'd0;
        norm_w = amp_q >> sh_w;
        if (amp_q == 32'd0 || q_msb < 6'd12)
            h_w = 9'd0;
        else if (qm6 > 6'd15)
            h_w = 9'd255;
        else
            h_w = {qm6[3:0], norm_w[3:0]};
    end

    wire [8:0]  g_w    = h_w + {1'b0, tilt_w};       // <= 255 + 118 = 373
    wire [25:0] mean_p = gsum * 16'd820;             // floor(sum/80) exactly
    wire [8:0]  mean_w = mean_p[24:16];
    wire [8:0]  ref_dec = (ref == 9'd0) ? 9'd0 : (ref - 9'd1);

    // pass B: contrast gain + head, clamp, peak hold
    wire signed [10:0] gd = $signed({1'b0, g_q}) - $signed({1'b0, ref});
    wire signed [11:0] gc = (gd <<< 1) + 12'sd132;
    // win_live = at least one band of this window had a non-zero amplitude.
    // Real audio always trips it, so the frozen preview look is untouched; an
    // all-silent window collapses to zero, which is what keeps the inherited
    // P1 requirement "stop playback -> bars AND peak caps fall to 0" true.
    wire [8:0]  h2_raw = gc[11] ? 9'd0 : ((gc > 12'sd255) ? 9'd255 : gc[8:0]);
    wire [8:0]  h2_w   = win_live ? h2_raw : 9'd0;
    wire [8:0]  f2_w = (pk_q >= DEC_W) ? (pk_q - DEC_W) : 9'd0;
    wire [8:0]  pk_w2 = (h2_w > f2_w) ? h2_w : f2_w;

    // ---------------------------------------------------------------- FSM
    wire signed [16:0] lr_sum    = samp_l + samp_r;
    wire               strobe_go = en & samp_strobe & (state == S_WAIT);

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            state     <= S_WAIT;
            sub       <= 3'd0;
            slot      <= 7'd0;
            s_cnt     <= 9'd0;
            last_win  <= 1'b0;
            en_d      <= 1'b0;
            x_hold    <= 16'sd0;
            ram_we    <= 1'b0;
            gwe       <= 1'b0;
            pkwe      <= 1'b0;
            dwe       <= 1'b0;
            ram_waddr <= 7'd0;
            ram_raddr <= 7'd0;
            gwa       <= 7'd0;
            gra       <= 7'd0;
            pkwa      <= 7'd0;
            pra       <= 7'd0;
            dwa       <= 7'd0;
            ram_wdata    <= 32'sd0;
            ram_wdata_s2 <= 32'sd0;
            gwd       <= 9'd0;
            pkwd      <= 9'd0;
            dwd       <= 18'd0;
            amp_q     <= 32'sd0;
            gsum      <= 16'd0;
            ref       <= 9'd0;
            win_live  <= 1'b0;
            // NOTE: the rams have NO reset branch on purpose.  Resetting a
            // memory array makes TD drop BRAM inference (it would build
            // 80x32 flops instead of a block ram).  All five arrays are
            // wiped in hardware by the S_CLR pass that runs on every en
            // rising edge, which is also what keeps a re-entry clean.
        end else if (en) begin
            en_d <= 1'b1;
            case (state)
                // ------------------------------------------------ WAIT
                S_WAIT: begin
                    ram_we <= 1'b0;
                    gwe    <= 1'b0;
                    pkwe   <= 1'b0;   // the last DYNB write samples on
                    dwe    <= 1'b0;   // this edge, so only clear here
                    if (!en_d) begin
                        state <= S_CLR;      // one-shot wipe on en rise
                        slot  <= 7'd0;
                        sub   <= 3'd0;
                    end else if (strobe_go) begin
                        // mono sample = (L+R)>>1 (arithmetic, floor)
                        x_hold   <= lr_sum[16:1];
                        last_win <= (s_cnt == S_LAST);
                        s_cnt    <= (s_cnt == S_LAST) ? 9'd0 : (s_cnt + 9'd1);
                        slot     <= 7'd0;
                        sub      <= 3'd0;
                        state    <= S_RUN;
                    end
                end
                // ------------------------------------------- S_CLR
                S_CLR: begin
                    ram_we      <= 1'b1;
                    ram_waddr   <= slot;
                    ram_wdata   <= 32'sd0;
                    ram_wdata_s2<= 32'sd0;
                    gra         <= slot;
                    pkwa        <= slot;
                    pkwd        <= 9'd0;
                    pkwe        <= 1'b1;
                    dwa         <= slot;
                    dwd         <= 18'd0;
                    dwe         <= 1'b1;
                    gwa         <= slot;
                    gwd         <= 9'd0;
                    gwe         <= 1'b1;
                    slot        <= slot_nxt;
                    if (slot == LAST_SLOT) begin
                        gsum  <= 16'd0;
                        ref   <= 9'd0;
                        win_live <= 1'b0;
                        state <= S_WAIT;
                        sub   <= 3'd0;
                        // do NOT clear the write enables here: the
                        // mem[79] write samples on the NEXT edge
                    end
                end
                // ------------------------------------------- S_RUN
                S_RUN: begin
                    if (sub == 3'd0) begin
                        ram_we    <= 1'b0;
                        ram_raddr <= slot;        // read s1/s2 of band slot
                        sub       <= 3'd1;
                    end else if (sub == 3'd1) begin
                        sub <= 3'd2;              // ram q valid next cycle
                    end else begin                // sub == 2: q valid now
                        ram_we       <= 1'b1;
                        ram_waddr    <= slot;
                        ram_wdata    <= s_next[31:0];   // new s1
                        ram_wdata_s2 <= s1_q;           // new s2 = old s1
                        ram_raddr    <= slot_nxt;       // prefetch next band
                        sub          <= 3'd0;
                        if (slot == LAST_SLOT) begin
                            slot  <= 7'd0;
                            sub   <= 3'd0;
                            state <= last_win ? S_DYNA : S_WAIT;
                        end else begin
                            slot <= slot + 7'd1;
                        end
                    end
                end
                // ---------------------------- S_DYNA (pass A, 2 cyc/band)
                S_DYNA: begin
                    if (sub == 3'd0) begin
                        ram_we    <= 1'b0;
                        ram_raddr <= slot;
                        gwe       <= 1'b0;
                        gsum      <= 16'd0;   // per-window accumulator!
                        sub       <= 3'd1;
                    end else if (sub == 3'd1) begin
                        sub <= 3'd2;
                    end else if (sub == 3'd2) begin
                        // s1_q/s2_q valid for `slot`: latch amplitude and
                        // wipe the state pair on the same visit
                        amp_q        <= amp_mx;
                        if (slot == 7'd0) win_live <= (amp_mx != 32'd0);
                        else              win_live <= win_live | (amp_mx != 32'd0);
                        ram_we       <= 1'b1;
                        ram_waddr    <= slot;
                        ram_wdata    <= 32'sd0;
                        ram_wdata_s2 <= 32'sd0;
                        ram_raddr    <= slot_nxt;
                        sub          <= 3'd3;
                    end else begin                   // sub == 3
                        // h_w (from amp_q) + tilt -> g_k, accumulate, store
                        gwe  <= 1'b1;
                        gwa  <= slot;
                        gwd  <= g_w;
                        gsum <= gsum + {7'd0, g_w};
                        ram_we <= 1'b0;
                        if (slot == LAST_SLOT) begin
                            state <= S_REF;
                            sub   <= 3'd0;
                        end else begin
                            slot <= slot_nxt;
                            sub  <= 3'd2;
                        end
                    end
                end
                // ------------------------------------------- S_REF
                S_REF: begin
                    gwe    <= 1'b0;
                    ram_we <= 1'b0;
                    ref    <= (mean_w > ref_dec) ? mean_w : ref_dec;
                    slot   <= 7'd0;
                    sub    <= 3'd0;
                    state  <= S_DYNB;
                end
                // ---------------------------- S_DYNB (pass B, 2 cyc/band)
                // Two cycles, not one, and that is not slack: a ram output
                // register samples the address of the PREVIOUS cycle, so the
                // address advanced in the cycle that consumes the data only
                // takes effect one cycle too late -- a 1-cycle-per-band loop
                // reads band k-1 while writing band k (caught by the TB as a
                // whole-spectrum shift).  sub2 consumes+writes, sub3 lets the
                // freshly issued address settle.
                S_DYNB: begin
                    if (sub == 3'd0) begin
                        gra  <= 7'd0;
                        pra  <= 7'd0;
                        slot <= 7'd0;
                        sub  <= 3'd1;
                    end else if (sub == 3'd1) begin
                        sub <= 3'd2;              // g_q/pk_q valid now
                    end else if (sub == 3'd2) begin
                        // g_q and pk_q are valid for `slot`
                        pkwe <= 1'b1;
                        pkwa <= slot;
                        pkwd <= pk_w2;
                        dwe  <= 1'b1;
                        dwa  <= slot;
                        dwd  <= {pk_w2, h2_w};
                        gra  <= slot_nxt;
                        pra  <= slot_nxt;
                        sub  <= 3'd3;
                    end else begin                // sub == 3: address settles
                        if (slot == LAST_SLOT) begin
                            state <= S_WAIT;      // write enables cleared
                            sub   <= 3'd0;        // there, after they sample
                        end else begin
                            slot <= slot_nxt;
                            sub  <= 3'd2;
                        end
                    end
                end
                default: state <= S_WAIT;
            endcase
        end else begin
            // en = 0: frozen.  The en falling edge re-arms the S_CLR
            // one-shot for the next session.
            en_d   <= 1'b0;
            ram_we <= 1'b0;
            gwe    <= 1'b0;
            pkwe   <= 1'b0;
            dwe    <= 1'b0;
            state  <= S_WAIT;
        end
    end
endmodule
`default_nettype wire
