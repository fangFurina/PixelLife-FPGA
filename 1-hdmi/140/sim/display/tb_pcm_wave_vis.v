`timescale 1ns/1ps
/*********************************************************************
 * tb_pcm_wave_vis.v -- 84-A1(rev2, 84_a1_02) unit TB for the bottom-band
 * PCM waveform overlay.  Verification architecture:
 *
 *   渲染路径 = 独立算术重推导: 从 DUT 的 ram_q/shift(延迟一拍的对齐副本)
 *     出发, 用 TB 内另一套整数算术(shift→sat→y→row→color→gate)重算期望
 *     像素, 与 rgb_out 逐像素比对。全实例 7 信号统一 2 拍(BRAM 1 拍 + 输出
 *     寄存 1 拍), 检查用一级延迟线对齐。
 *   捕获路径 = 合同不变量(直接观测 DUT 状态):
 *     I1 disp 只在 vsync 上升沿翻转, 每帧至多一次;
 *     I2 显示页整帧不被写: vsync 时快照显示页 400 格, 下个 vsync 全等;
 *     I3 换入页无 X(板上 BRAM 零底, 仿真 X 视为未写违反"完成=全覆盖");
 *     I4 swap_do 为真的当拍, 被换入页必 done(覆盖计数合同)。
 *   独立数据检查(rev2 新增, 外审修正): 递增配对样本序列
 *     s(2k)=a_k, s(2k+1)=a_k+1, a_k = (2k+128) mod 256 -- 每个提交点的值
 *     恒等于偶数字节 a_k(配对相位无关), 相邻提交点差恒 +2 (mod 256)。
 *     每次换页核对显示页 400 格: 环差全为 +2, 恰一处为回绕差 226
 *     (= -(399*2) mod 256)。换页沿"RAM 已写而指针未推进"(a1_01 漏洞)会
 *     产生 +4 跳变或奇数值, 立即被抓。
 *   行为用例: 满幅±/左右反相/方波/静音衰减/隐藏/重入重捕获空窗/三主题色
 *     (晨光 FC8 暖金)/en=0 逐位直通/WAVE_EN=0 组合直通/流信号 2 拍对齐。
 *********************************************************************/
`default_nettype none
module tb_pcm_wave_vis;
    localparam HMAX = 11'd1056, VMAX = 11'd628;
    localparam [23:0] COL0 = 24'hFFCC88, COL1 = 24'h77DDCC, COL2 = 24'h8899FF;

    reg clk = 1'b0;
    always #12.5 clk = ~clk;            // 40 MHz video domain

    reg rst_n = 1'b0;
    reg        strobe = 1'b0;
    reg [1:0]  theme_sel = 2'd0;
    reg        en = 1'b1;
    wire signed [15:0] sl_w;            // driven by the assign in sources section
    wire signed [15:0] sr_w;

    reg        hs = 1'b0, vs = 1'b0, de = 1'b0;
    reg [10:0] hpos = 11'd0, vpos = 11'd0;
    reg [23:0] rgb_in = 24'd0;

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin hpos <= 11'd0; vpos <= 11'd0; end
        else if (hpos == HMAX-11'd1) begin
            hpos <= 11'd0;
            vpos <= (vpos == VMAX-11'd1) ? 11'd0 : (vpos + 11'd1);
        end else hpos <= hpos + 11'd1;
    end
    always @* begin
        de  = (hpos < 11'd800) && (vpos < 11'd600);
        vs  = (vpos >= 11'd1)  && (vpos < 11'd5);
        rgb_in = {hpos[7:0], vpos[7:0], 8'h3C};
    end

    wire        hs_f, vs_f, de_f;
    wire [10:0] hpos_f, vpos_f;
    wire [23:0] rgb_f;
    pcm_wave_vis #(.WAVE_EN(0)) dut_fold (
        .clk_pixel(clk), .rst_n(rst_n),
        .samp_strobe(strobe), .samp_l(sl_w), .samp_r(sl_w),
        .theme_sel(theme_sel), .en(en),
        .hs_in(hs), .vs_in(vs), .de_in(de), .hpos_in(hpos), .vpos_in(vpos),
        .rgb_in(rgb_in),
        .hs_out(hs_f), .vs_out(vs_f), .de_out(de_f),
        .hpos_out(hpos_f), .vpos_out(vpos_f), .rgb_out(rgb_f));

    wire        hs_o, vs_o, de_o;
    wire [10:0] hpos_o, vpos_o;
    wire [23:0] rgb_o;
    pcm_wave_vis #(.WAVE_EN(1)) dut (
        .clk_pixel(clk), .rst_n(rst_n),
        .samp_strobe(strobe), .samp_l(sl_w), .samp_r(sr_w),
        .theme_sel(theme_sel), .en(en),
        .hs_in(hs), .vs_in(vs), .de_in(de), .hpos_in(hpos), .vpos_in(vpos),
        .rgb_in(rgb_in),
        .hs_out(hs_o), .vs_out(vs_o), .de_out(de_o),
        .hpos_out(hpos_o), .vpos_out(vpos_o), .rgb_out(rgb_o));

    // ---------------- sample sources (single driver) ---------------------
    reg signed [15:0] sl_base = 16'sd0, sr_base = 16'sd0;
    reg sq_en = 1'b0, sq = 1'b0, ramp_en = 1'b0;
    integer sqc = 0, rn = 0;
    // ramp pattern: pair (a, a+1), a = (2k+128) mod 256 -> committed point = a
    wire [7:0] ramp_a = (rn & 8'hFE) + 8'h80;
    wire [7:0] ramp_s = rn[0] ? (ramp_a + 8'd1) : ramp_a;
    always @(posedge clk) begin
        if (rst_n && strobe) rn = rn + 1;
        if (sq_en) begin
            if (sqc == 0) begin sq <= ~sq; sqc <= 33319; end
            else          sqc <= sqc - 1;
        end else begin
            sq <= 1'b0; sqc <= 0;
        end
    end
    assign sl_w = ramp_en ? {ramp_s, 8'b0}
                          : (sq_en ? (sq ? 16'sd32000 : -16'sd32000) : sl_base);
    assign sr_w = ramp_en ? sl_w : (sq_en ? sl_w : sr_base);

    // ---------------- strobe generator: 1 pulse / 833 cycles -------------
    // + nudge 模式(强制碰撞): 自然节奏下 strobe 撞上 vsync 沿的概率 ~1/800,
    // 递增序列检查几乎遇不到碰撞; nudge 在换页挂起(pending done)的帧, 把该帧
    // 唯一一个 strobe 精确放到 vsync 上升沿那一拍(与 swap_do 同一 posedge 求
    // 值), 使"换页撞提交"成为确定性事件(ph=0 的那帧先翻转相位, 下一帧必撞)。
    reg strobe_en = 1'b0;
    reg [9:0]  scnt = 10'd0;
    reg        nudge = 1'b0;
    integer    collision_hits = 0;
    wire       pend_done = dut.g_wave.disp ? dut.g_wave.done_a : dut.g_wave.done_b;
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            strobe <= 1'b0; scnt <= 10'd0; nudge <= 1'b0;
        end else if (nudge) begin
            // 单 strobe 落在 vsync 沿那一拍: 采样发生在 (vpos==0,hpos==1055)
            // 的下一拍 = swap_do 求值的同一 posedge
            strobe <= (vpos == 11'd0) && (hpos == HMAX-11'd1);
            if ((vpos == 11'd1) && (hpos == 11'd1)) nudge <= 1'b0;
        end else begin
            if (ramp_en && (vpos == VMAX-11'd1) && (hpos == 11'd0)
                && (pend_done === 1'b1) && (collision_hits < 3))
                nudge <= 1'b1;
            if (strobe_en) begin
                if (scnt == 10'd0) begin strobe <= 1'b1; scnt <= 10'd832; end
                else               begin strobe <= 1'b0; scnt <= scnt - 10'd1; end
            end else begin
                strobe <= 1'b0; scnt <= 10'd0;
            end
        end
    end
    // 真碰撞计数: strobe 与 swap_do 同拍且 ph=1(发生提交)
    always @(posedge clk) begin
        if (rst_n && strobe && dut.g_wave.swap_do && dut.g_wave.ph)
            collision_hits = collision_hits + 1;
    end

    // ---------------- checkers -------------------------------------------
    integer errors, cmp_band, cmp_drawn, cmp_fold, cmp_stream;
    integer obs_color0, obs_color1, obs_color2, obs_reblank, obs_swaps;
    integer obs_shift17, obs_hidden, obs_mute_dec, ramp_pages;
    reg [7:0] shadow [0:399];       // displayed-page snapshot (invariant I2)
    reg       shadow_v = 1'b0;
    reg       prev_disp = 1'b0;
    reg       vs_d = 1'b0;
    reg       pv_prev = 1'b0;
    integer   i, ramp_frames, j2;
    integer   n_ok2, n_gap, dcur;

    function [23:0] col_ref(input [1:0] sel);
        begin
            case (sel)
                2'd0:    col_ref = COL0;
                2'd1:    col_ref = COL1;
                default: col_ref = COL2;
            endcase
        end
    endfunction

    // 2-cycle alignment delay lines (stream) + 1-cycle DUT-internal copies
    reg [10:0] q_h0, q_h1, q_v0, q_v1;
    reg        q_de0, q_de1, q_hs0, q_hs1, q_vs0, q_vs1;
    reg [23:0] q_rgb0, q_rgb1;
    reg        q_en_d;
    reg signed [7:0] ram_q_d;
    reg        pv_d, hid_d;
    reg [3:0]  sh_d;
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            q_h0<=0; q_h1<=0; q_v0<=0; q_v1<=0;
            q_de0<=0; q_de1<=0; q_hs0<=0; q_hs1<=0; q_vs0<=0; q_vs1<=0;
            q_rgb0<=0; q_rgb1<=0; q_en_d<=1'b1;
            ram_q_d<=8'sd0; pv_d<=1'b0; hid_d<=1'b0; sh_d<=4'd0;
        end else begin
            q_h0<=hpos;  q_h1<=q_h0;   q_v0<=vpos;  q_v1<=q_v0;
            q_de0<=de;   q_de1<=q_de0; q_hs0<=hs;   q_hs1<=q_hs0;
            q_vs0<=vs;   q_vs1<=q_vs0; q_rgb0<=rgb_in; q_rgb1<=q_rgb0;
            q_en_d<=en;
            ram_q_d <= dut.g_wave.ram_q;
            pv_d    <= dut.g_wave.page_valid;
            hid_d   <= dut.g_wave.hidden;
            sh_d    <= dut.g_wave.shift;
        end
    end

    integer quiet, va_i, oa, y_ref, sh_now;
    reg [23:0] exp_c;
    reg draw_ref;

    // vs edge bookkeeping (page invariants + ramp data check) at posedge
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            vs_d <= 1'b0; prev_disp <= 1'b0; shadow_v <= 1'b0;
            ramp_frames <= 0;
        end else begin
            vs_d <= vs;
            if (vs && !vs_d) begin
                if (ramp_en) ramp_frames <= ramp_frames + 1;
                // I1: disp changes only here (once per frame at most)
                if (dut.g_wave.disp !== prev_disp) begin
                    obs_swaps = obs_swaps + 1;
                    // I3: swapped-in page must be X-free (fully covered)
                    for (i = 0; i < 400; i = i + 1) begin
                        if (^dut.g_wave.pmem[{dut.g_wave.disp, i[8:0]}] === 1'bx) begin
                            errors = errors + 1;
                            if (errors < 10)
                                $display("FAIL I3 swapped-in page has X at e[%0d] t=%0t", i, $time);
                        end
                    end
                    // RAMP: displayed page = 400 consecutive committed points
                    // (cyclic order, rotation-invariant): all adjacent diffs
                    // +2 (mod 256), exactly one wrap diff 226.
                    if (ramp_en && (ramp_frames >= 5)) begin
                        n_ok2 = 0; n_gap = 0;
                        for (i = 0; i < 400; i = i + 1) begin
                            j2 = (i + 1) % 400;
                            dcur = (dut.g_wave.pmem[{dut.g_wave.disp, j2[8:0]}]
                                  - dut.g_wave.pmem[{dut.g_wave.disp, i[8:0]}]) & 255;
                            if (dcur == 2)   n_ok2 = n_ok2 + 1;
                            else if (dcur == 226) n_gap = n_gap + 1;
                            else begin
                                errors = errors + 1;
                                if (errors < 10)
                                    $display("FAIL RAMP e[%0d]->e[%0d] diff=%0d (expect 2/226) t=%0t",
                                             i, j2, dcur, $time);
                            end
                        end
                        if (n_gap != 1 || n_ok2 != 399) begin
                            errors = errors + 1;
                            if (errors < 10)
                                $display("FAIL RAMP page shape ok2=%0d gap=%0d t=%0t", n_ok2, n_gap, $time);
                        end else ramp_pages = ramp_pages + 1;
                    end
                end else if (shadow_v) begin
                    // no swap this frame: displayed page must be untouched
                    for (i = 0; i < 400; i = i + 1) begin
                        if (dut.g_wave.pmem[{dut.g_wave.disp, i[8:0]}] !== shadow[i]) begin
                            errors = errors + 1;
                            if (errors < 10)
                                $display("FAIL I2 displayed page written e[%0d] %h!=%h t=%0t",
                                         i, dut.g_wave.pmem[{dut.g_wave.disp, i[8:0]}], shadow[i], $time);
                        end
                    end
                end
                // snapshot for the next frame's I2 check
                for (i = 0; i < 400; i = i + 1)
                    shadow[i] = dut.g_wave.pmem[{dut.g_wave.disp, i[8:0]}];
                shadow_v  <= 1'b1;
                prev_disp <= dut.g_wave.disp;
            end
        end
    end

    // I4 (exact-cycle): a swap fires only when the swapped-in page is done
    always @(posedge clk) begin
        if (rst_n && dut.g_wave.swap_do) begin
            if (dut.g_wave.disp) begin   // pending page = ~disp = page 0
                if (dut.g_wave.done_a !== 1'b1) begin
                    errors = errors + 1;
                    if (errors < 10) $display("FAIL I4 swap with done_a!=1 t=%0t", $time);
                end
            end else begin               // pending page = page 1
                if (dut.g_wave.done_b !== 1'b1) begin
                    errors = errors + 1;
                    if (errors < 10) $display("FAIL I4 swap with done_b!=1 t=%0t", $time);
                end
            end
        end
    end

    // I5 (统一采样合同): 每次提交(strobe && ph, 非重捕获拍)必推进 pc
    // (mod 400) -- a1_01 曾在换页沿"RAM 已写而指针冻结", 本不变量在强制
    // 碰撞下直接现形。
    reg        i5_commit_d = 1'b0;
    reg [8:0]  i5_pc_d = 9'd0;
    always @(posedge clk) begin
        if (!rst_n) begin
            i5_commit_d <= 1'b0; i5_pc_d <= 9'd0;
        end else begin
            if (i5_commit_d) begin
                if (dut.g_wave.pc !== ((i5_pc_d == 9'd399) ? 9'd0 : (i5_pc_d + 9'd1))) begin
                    errors = errors + 1;
                    if (errors < 10)
                        $display("FAIL I5 commit did not advance pc (%0d -> %0d) t=%0t",
                                 i5_pc_d, dut.g_wave.pc, $time);
                end
            end
            i5_commit_d <= strobe && dut.g_wave.ph &&
                           !(dut.g_wave.q8_nz && dut.g_wave.hidden);  // 重捕获拍豁免
            i5_pc_d     <= dut.g_wave.pc;
        end
    end

    // mute/decay contract (frame level, direct observation)
    integer mute_prev = 0;
    always @(posedge clk) begin
        if (rst_n && vs && !vs_d) begin
            if (dut.g_wave.mute_cnt > mute_prev) obs_mute_dec = obs_mute_dec + 1;
            mute_prev = dut.g_wave.mute_cnt;
            if (dut.g_wave.shift >= 4'd1 && dut.g_wave.shift <= 4'd7)
                obs_shift17 = obs_shift17 + 1;
            if (dut.g_wave.hidden) obs_hidden = obs_hidden + 1;
            if (pv_prev && !dut.g_wave.page_valid) obs_reblank = obs_reblank + 1;
            pv_prev = dut.g_wave.page_valid;
        end
    end

    // per-cycle checkers, settled values at negedge
    always @(negedge clk) begin
        if (rst_n) begin
            // ---- fold instance: same-cycle bit-exact pass-through ----
            if (hs_f !== hs || vs_f !== vs || de_f !== de ||
                hpos_f !== hpos || vpos_f !== vpos || rgb_f !== rgb_in) begin
                errors = errors + 1;
                if (errors < 10) $display("FAIL fold passthrough t=%0t", $time);
            end else cmp_fold = cmp_fold + 1;
            // ---- full instance: exact 2-cycle stream alignment ----
            if (hs_o !== q_hs1 || vs_o !== q_vs1 || de_o !== q_de1 ||
                hpos_o !== q_h1 || vpos_o !== q_v1) begin
                errors = errors + 1;
                if (errors < 10) $display("FAIL stream 2-cycle alignment t=%0t", $time);
            end else cmp_stream = cmp_stream + 1;
            if (quiet > 2) begin
                // render oracle on the 2-cycle-aligned pixel
                if (q_de1 && (q_h1 >= 11'd1) && (q_h1 <= 11'd799) &&
                    (q_v1 >= 11'd520) && (q_v1 <= 11'd548)) begin
                    cmp_band = cmp_band + 1;
                    sh_now = sh_d;
                    va_i = ram_q_d >>> sh_now;
                    oa = va_i >>> 3;
                    if (oa > 13)  oa = 13;
                    if (oa < -13) oa = -13;
                    y_ref = 534 - oa;
                    draw_ref = q_en_d && pv_d && (sh_now < 8) &&
                               (q_v1 == y_ref || q_v1 == y_ref + 1);
                    exp_c = draw_ref ? col_ref(theme_sel) : q_rgb1;
                    if (rgb_o !== exp_c) begin
                        errors = errors + 1;
                        if (errors < 10)
                            $display("FAIL band x=%0d y=%0d got=%h exp=%h (draw_ref=%b yref=%0d ramqd=%h sh=%0d) t=%0t",
                                     q_h1, q_v1, rgb_o, exp_c, draw_ref, y_ref,
                                     ram_q_d, sh_now, $time);
                    end
                    if (draw_ref) begin
                        cmp_drawn = cmp_drawn + 1;
                        case (theme_sel)
                            2'd0:    obs_color0 = obs_color0 + 1;
                            2'd1:    obs_color1 = obs_color1 + 1;
                            default: obs_color2 = obs_color2 + 1;
                        endcase
                    end
                end
            end
        end
    end

    always @(posedge clk) begin
        if (rst_n) begin
            if (strobe || (vs && !vs_d)) quiet = 0; else quiet = quiet + 1;
        end
    end

    // ---------------- stimulus -------------------------------------------
    integer f;
    task wait_frames(input integer n);
        begin for (f = 0; f < n; f = f + 1) @(posedge vs); end
    endtask
    task run_frames(input integer n, input signed [15:0] l, input signed [15:0] r);
        begin
            sl_base = l; sr_base = r; strobe_en = 1'b1;
            wait_frames(n);
            strobe_en = 1'b0;
        end
    endtask

    initial begin
        errors=0; cmp_band=0; cmp_drawn=0; cmp_fold=0; cmp_stream=0;
        obs_color0=0; obs_color1=0; obs_color2=0; obs_reblank=0; obs_swaps=0;
        obs_shift17=0; obs_hidden=0; obs_mute_dec=0; ramp_pages=0; quiet=1000;
        ramp_frames=0;
        strobe_en = 1'b0;
        repeat (10) @(posedge clk);
        rst_n = 1'b1;

        // two frames with no samples -- band stays blank (page_valid=0)
        wait_frames(2);
        // C8: incrementing pair pattern, 14 frames (independent capture check)
        ramp_en = 1'b1; strobe_en = 1'b1;
        wait_frames(14);
        strobe_en = 1'b0; ramp_en = 1'b0;
        // C2: flat +full-scale (top line) for 8 frames
        run_frames(8, 16'sd32000, 16'sd32000);
        // C3: L/R inverse (centre line) 2 frames
        run_frames(2, 16'sd32000, -16'sd32000);
        // C3b: square wave +-full-scale, 6 frames (x alignment)
        sq_en = 1'b1; strobe_en = 1'b1;
        wait_frames(6);
        strobe_en = 1'b0; sq_en = 1'b0;
        // C5: image-mode stop -- NO strobes at all for 12 frames (decay+hide)
        wait_frames(12);
        // C5b: audio-mode idle path -- zero samples keep coming (decay+hide)
        run_frames(4, 16'sd0, 16'sd0);
        // C6: recapture after hidden -- bottom line, band must blank first
        run_frames(6, -16'sd32000, -16'sd32000);
        // C7: theme colors while playing
        theme_sel = 2'd1; run_frames(2, 16'sd32000, 16'sd32000);
        theme_sel = 2'd2; run_frames(2, -16'sd32000, -16'sd32000);
        theme_sel = 2'd0;
        // en=0 for 2 frames with live samples: pure passthrough
        en = 1'b0; run_frames(2, 16'sd32000, -16'sd32000); en = 1'b1;
        // settle
        wait_frames(1);

        // ---- 89-A0 activity counters (passive monitor; no stimulus change) ----
        $display("STATS92_WAVE cyc=%0d ramq_chg=%0d ra_chg=%0d draw_cyc=%0d ren=%0d",
                 s89_cyc, s89_ramq, s89_ra, s89_draw, s89_ren);
        $display("COVERAGE band=%0d drawn=%0d stream=%0d fold=%0d swaps=%0d ramp_pages=%0d collisions=%0d reblank=%0d hidden=%0d mute_dec=%0d sh17=%0d col0=%0d col1=%0d col2=%0d",
                 cmp_band, cmp_drawn, cmp_stream, cmp_fold, obs_swaps,
                 ramp_pages, collision_hits, obs_reblank, obs_hidden, obs_mute_dec, obs_shift17,
                 obs_color0, obs_color1, obs_color2);
        if (errors == 0 &&
            cmp_band  > 200000 && cmp_drawn > 20000 && cmp_stream > 200000 &&
            cmp_fold  > 200000 && obs_swaps > 10 && ramp_pages > 2 &&
            collision_hits > 0 &&
            obs_reblank > 0 && obs_hidden > 3 && obs_mute_dec > 3 &&
            obs_shift17 > 2 &&
            obs_color0 > 1000 && obs_color1 > 200 && obs_color2 > 200)
            $display("TEST_PASS tb_pcm_wave_vis all_checks");
        else
            $display("TEST_FAIL tb_pcm_wave_vis errors=%0d coverage insufficient", errors);
        $finish;
    end

    // ---- 89-A0 activity counters: wave RAM read-side activity baseline ----
    integer s89_cyc = 0, s89_ramq = 0, s89_ra = 0, s89_draw = 0, s89_ren = 0;
    reg signed [7:0] s89_ramq_p = 8'bx;
    reg [9:0] s89_ra_p = 10'bx;
    always @(posedge clk) begin
        if (rst_n) begin
            s89_cyc = s89_cyc + 1;
            if (dut.g_wave.ram_q !== s89_ramq_p) begin
                s89_ramq = s89_ramq + 1; s89_ramq_p = dut.g_wave.ram_q;
            end
            if (dut.g_wave.ra !== s89_ra_p) begin
                s89_ra = s89_ra + 1; s89_ra_p = dut.g_wave.ra;
            end
            if (dut.g_wave.draw) s89_draw = s89_draw + 1;
            if (dut.g_wave.rd_en) s89_ren = s89_ren + 1;
        end
    end

    initial begin
        #1_300_000_000;
        $display("TEST_FAIL tb_pcm_wave_vis TIMEOUT");
        $finish;
    end
endmodule
`default_nettype wire
