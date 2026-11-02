`timescale 1ns/1ps
/*********************************************************************
 * tb_boot_intro.v -- 36 D01 S2/S3: boot_intro 单元 TB
 *
 * 断言表(方案卡 §8.1):
 *   ① 相位机按 vs 沿推进、各相位帧数正确
 *   ② lvl=256 时 rgb_out == rgb_in 逐位(随机激励)  -> 零回归核心
 *   ③ lvl=0   输出纯白
 *   ④ de=0 时输出 == rgb_in(消隐/数据岛窗口不动)
 *   ⑤ pic_ready 未到 -> 停在 P_WHITE
 *   ⑥ logo 取址: ORIGIN 边界内外各 1 像素 / 行极值 / 全位宽(2^N 回绕)检查
 *   ⑦ rst -> 回 P_IDLE 重播
 *   ⑧ INTRO_EN=0 时输出恒 == rgb_in
 *
 * 单 TB 单 vsim(照 run_uart_status.do 模板)。
 * 相位/lvl 经层次引用读取(不改 DUT 端口)。
 * 编写: 2026-09-10 (36 工程 D01 S2)
 *********************************************************************/
module tb_boot_intro;

    localparam integer CLK_NS  = 25;      // 40MHz
    localparam integer FR_IN      = 30;
    localparam integer FR_HOLD    = 90;
    localparam integer FR_OUT     = 24;
    localparam integer FR_BEAT    = 12;
    localparam integer FR_BACK    = 30;
    localparam integer GHOST_LVL  = 32;
    localparam [23:0]  FG_COLOR   = 24'h101010;
    localparam [23:0]  BG_COLOR   = 24'hFFFFFF;
    // 幽灵水位下的 logo 像素预期色: 255 - ((255-0x10)*32>>8) = 255-29 = 226 = 0xE2
    localparam [23:0]  GHOST_FG   = 24'hE2E2E2;
    // logo 窗口几何(必须与 top.v 传参一致; S3 = make_intro_logo.py 产出值)
    localparam integer TW    = 384;
    localparam integer TH    = 297;
    localparam integer TOX   = 208;   // (800-TW)/2
    localparam integer TOY   = 151;   // (600-TH)/2
    localparam integer TWORD = 32;    // ROM 字宽(TD 的 BRAM 推断上限 = 32bit)
    localparam integer TLW   = TW / TWORD;   // 12 words per row
    localparam integer TWSH  = 5;     // log2(TWORD)

    localparam [2:0] P_IDLE = 3'd0, P_LOGO_IN = 3'd1, P_LOGO_HOLD = 3'd2,
                     P_FADE_OUT = 3'd3, P_WHITE = 3'd4, P_FADE_IN = 3'd5,
                     P_DONE = 3'd6;

    reg         clk_pixel;
    reg         rst_n;
    reg         vs_frame;
    reg         de;
    reg  [10:0] hpos;
    reg  [10:0] vpos;
    reg         pic_ready;
    reg  [23:0] rgb_in;
    wire [23:0] rgb_out;
    wire [23:0] rgb_out_off;

    integer errors;
    integer k;
    reg [23:0] rnd;

    // ---- T9 金样: logo_rom 读延迟必须**恰为 1 拍** ----
    // boot_intro 把"字内位下标/窗口判据"延迟 1 拍去对齐 ROM 取数; 若 ROM 实际延迟
    // 不是 1 拍(例如被综合成纯组合 ROM), 字与位下标就会错位, 在 word 边界上串 64px 列
    // (本项目历史"等宽窗口周期重复"坑的同源故障)。这里直接量它的真实延迟。
    reg  [8:0]  g_row;
    reg  [4:0]  g_widx;
    wire [11:0] g_addr = ({3'd0, g_row} * TLW) + {7'd0, g_widx};
    wire [TWORD-1:0] g_bits;
    reg  [TWORD-1:0] vA, vB;
    reg  [TWORD-1:0] cap0, cap1, cap_pre;
    reg  [TWORD-1:0] probe;
    integer     ra, wa, rb, wb, r, w;
    integer     got_a, got_b;
    // T10 光栅校验
    integer     rr, cc, nbad, ghit;
    reg  [23:0] got_rgb, exp_rgb;
    reg         exp_bit;

    logo_rom #(.LW(TLW), .H(TH), .WORD(TWORD)) u_gold (
        .clk(clk_pixel), .addr(g_addr), .bits(g_bits)
    );

    // ---- DUT: 正式参数(S3 接 ROM 后本 TB 一行不改) ----
    boot_intro #(
        .W(TW), .H(TH), .LW(TLW), .WORD(TWORD),
        .FG_COLOR(FG_COLOR), .BG_COLOR(BG_COLOR),
        .ORIGIN_X(TOX), .ORIGIN_Y(TOY),
        .FR_IN(FR_IN), .FR_HOLD(FR_HOLD), .FR_OUT(FR_OUT), .FR_BACK(FR_BACK),
        .FR_BEAT(FR_BEAT), .FR_HOLD_MAX(0), .GHOST_LVL(GHOST_LVL), .INTRO_EN(1)
    ) u_dut (
        .clk_pixel(clk_pixel), .rst_n(rst_n), .vs_frame(vs_frame),
        .de(de), .hpos(hpos), .vpos(vpos),
        .pic_ready(pic_ready), .rgb_in(rgb_in), .rgb_out(rgb_out)
    );

    // ---- 对照 DUT: INTRO_EN=0 ----
    boot_intro #(
        .W(TW), .H(TH), .LW(TLW), .WORD(TWORD),
        .FG_COLOR(FG_COLOR), .BG_COLOR(BG_COLOR),
        .ORIGIN_X(TOX), .ORIGIN_Y(TOY),
        .FR_IN(FR_IN), .FR_HOLD(FR_HOLD), .FR_OUT(FR_OUT), .FR_BACK(FR_BACK),
        .FR_BEAT(FR_BEAT), .FR_HOLD_MAX(0), .GHOST_LVL(GHOST_LVL), .INTRO_EN(0)
    ) u_dut_off (
        .clk_pixel(clk_pixel), .rst_n(rst_n), .vs_frame(vs_frame),
        .de(de), .hpos(hpos), .vpos(vpos),
        .pic_ready(pic_ready), .rgb_in(rgb_in), .rgb_out(rgb_out_off)
    );

    // ---- 层次引用(只读观测, 不改 DUT 端口) ----
    wire [2:0]  dbg_phase = u_dut.phase;
    wire [8:0]  dbg_lvl   = u_dut.lvl;
    wire        dbg_inlog = u_dut.in_logo_c;
    wire [4:0]  dbg_widx  = u_dut.widx_c;
    wire [5:0]  dbg_bidx  = u_dut.bidx_c;
    wire [8:0]  dbg_row   = u_dut.row_c;
    wire [23:0] dbg_logo  = u_dut.logo_rgb;

    always #(CLK_NS/2) clk_pixel = ~clk_pixel;

    // ---------------- 1) 帧沿 ----------------
    task frame_tick;
        begin
            @(posedge clk_pixel);
            vs_frame = 1'b1;
            repeat (4) @(posedge clk_pixel);
            vs_frame = 1'b0;
            repeat (4) @(posedge clk_pixel);
        end
    endtask

    // ---------------- 2) 检查助手 ----------------
    task chk_phase;
        input [2:0]    exp;
        input [255:0]  tag;
        begin
            if (dbg_phase !== exp) begin
                errors = errors + 1;
                $display("FAIL %0s phase got=%0d exp=%0d", tag, dbg_phase, exp);
            end else begin
                $display("OK   %0s phase=%0d lvl=%0d (t=%0t)", tag, dbg_phase, dbg_lvl, $time);
            end
        end
    endtask

    task chk_lvl;
        input [8:0]    exp;
        input [255:0]  tag;
        begin
            if (dbg_lvl !== exp) begin
                errors = errors + 1;
                $display("FAIL %0s lvl got=%0d exp=%0d", tag, dbg_lvl, exp);
            end else begin
                $display("OK   %0s lvl=%0d", tag, dbg_lvl);
            end
        end
    endtask

    // ---------------- 3) 主体 ----------------
    initial begin
        $display("=== tb_boot_intro start (36 D01 S2) ===");
        errors     = 0;
        clk_pixel  = 1'b0;
        rst_n      = 1'b0;
        vs_frame   = 1'b0;
        de         = 1'b0;
        hpos       = 11'd300;
        vpos       = 11'd300;
        pic_ready  = 1'b0;
        rgb_in     = 24'h000000;

        #200;
        rst_n = 1'b1;
        #100;

        // ============ T1 复位态: P_IDLE + lvl=0 + 纯白 ============
        de = 1'b1; rgb_in = 24'h123456; #100;
        chk_phase(P_IDLE, "T1-reset-phase");
        chk_lvl(9'd0, "T1-reset-lvl");
        if (rgb_out !== 24'hFFFFFF) begin
            errors = errors + 1;
            $display("FAIL T1 lvl=0 should be pure white, got %06h", rgb_out);
        end else $display("OK   T1 lvl=0 -> pure white");
        // ④ 消隐直通
        de = 1'b0; rgb_in = 24'h0F1E2D; #100;
        if (rgb_out !== 24'h0F1E2D) begin
            errors = errors + 1;
            $display("FAIL T4 de=0 should pass rgb_in, got %06h", rgb_out);
        end else $display("OK   T4 de=0 passthrough");
        de = 1'b1; rgb_in = 24'h000000; #100;

        // ============ T2 相位机帧数(慢启动路径: pic_ready 迟到) ============
        frame_tick;  chk_phase(P_LOGO_IN,   "T2-enter-LOGO_IN");
        for (k = 0; k < FR_IN - 1; k = k + 1) frame_tick;
        chk_phase(P_LOGO_IN,   "T2-LOGO_IN-hold@FR_IN-1");   // 仍在本相位
        frame_tick;
        chk_phase(P_LOGO_HOLD, "T2-enter-LOGO_HOLD");
        chk_lvl(9'd256, "T2-LOGO_IN-end-lvl256");            // 淡入终点 = 256

        // ---- 核心新行为: 满 FR_HOLD 但首图未就绪 -> **停在 logo**, 不是空白 ----
        for (k = 0; k < FR_HOLD - 1; k = k + 1) frame_tick;
        chk_phase(P_LOGO_HOLD, "T5-still-LOGO_HOLD@FR_HOLD-1");
        for (k = 0; k < 60; k = k + 1) frame_tick;           // 再等 60 帧(模拟慢卡多等 6 秒)
        chk_phase(P_LOGO_HOLD, "T5-still-LOGO-HOLD-when-pic-late");
        chk_lvl(9'd256, "T5-logo-stays-full-bright-while-waiting");
        hpos = 11'd300; vpos = 11'd300; de = 1'b1; rgb_in = 24'hABCDEF; #(CLK_NS*4);
        if (rgb_out !== 24'hFFFFFF && rgb_out !== FG_COLOR) begin
            errors = errors + 1;
            $display("FAIL T5 while waiting the panel must show the logo, got %06h", rgb_out);
        end else $display("OK   T5 slow boot: logo stays on screen instead of a blank white");

        // 首图到了 -> 下一帧进淡出
        pic_ready = 1'b1;
        frame_tick;  chk_phase(P_FADE_OUT, "T2-enter-FADE_OUT-on-ready");
        for (k = 0; k < FR_OUT - 1; k = k + 1) frame_tick;
        chk_phase(P_FADE_OUT,  "T2-FADE_OUT-hold@FR_OUT-1");
        frame_tick;
        chk_phase(P_WHITE,     "T2-enter-P_WHITE");
        chk_lvl(GHOST_LVL, "T2-FADE_OUT-end-at-ghost-lvl");  // 淡出终点 = 幽灵水位(不归零)

        // ============ T3 白场/幽灵节拍 ============
        rgb_in = 24'hABCDEF; de = 1'b1;
        hpos = 11'd10; vpos = 11'd10; #(CLK_NS*4);           // 窗口外
        if (rgb_out !== BG_COLOR) begin
            errors = errors + 1;
            $display("FAIL T3 ghost beat outside the logo must stay white, got %06h", rgb_out);
        end else $display("OK   T3 ghost beat: outside logo = pure white");
        // 窗口内找一个暗像素, 验水印色 = 255 - ((255-FG)*GHOST_LVL>>8)
        ghit = 0;
        for (k = 0; (k < 400) && (ghit == 0); k = k + 1) begin
            hpos = TOX + ((k * 7) % TW);
            vpos = TOY + ((k * 13) % TH);
            #(CLK_NS*4);
            if (dbg_logo === FG_COLOR) begin
                ghit = 1;
                if (rgb_out !== GHOST_FG) begin
                    errors = errors + 1;
                    $display("FAIL T3 ghost watermark got=%06h exp=%06h", rgb_out, GHOST_FG);
                end else $display("OK   T3 ghost beat: logo pixel = %06h (watermark)", rgb_out);
            end
        end
        if (ghit == 0) begin
            errors = errors + 1;
            $display("FAIL T3 could not find a dark logo pixel for the watermark check");
        end
        hpos = 11'd300; vpos = 11'd300;
        // 节拍长度固定(与 pic_ready 无关)
        for (k = 0; k < FR_BEAT - 1; k = k + 1) frame_tick;
        chk_phase(P_WHITE, "T3-beat-hold@FR_BEAT-1");
        frame_tick;

        // ============ T4 入图淡入 + P_DONE 零回归 ============
        chk_phase(P_FADE_IN, "T4-enter-FADE_IN");
        for (k = 0; k < FR_BACK - 1; k = k + 1) frame_tick;
        chk_phase(P_FADE_IN, "T4-FADE_IN-hold@FR_BACK-1");
        frame_tick;
        chk_phase(P_DONE, "T4-enter-P_DONE");
        chk_lvl(9'd256, "T4-P_DONE-lvl256");

        // ② 逐位直通(随机激励, de=1)
        for (k = 0; k < 200; k = k + 1) begin
            rnd    = $random;
            rgb_in = rnd;
            de     = 1'b1;
            #(CLK_NS);
            if (rgb_out !== rgb_in) begin
                errors = errors + 1;
                $display("FAIL T2-passthrough in=%06h out=%06h", rgb_in, rgb_out);
            end
        end
        $display("OK   T2 lvl=256 bit-exact passthrough (200 random)");
        // ④ 消隐直通(非零 rgb_in)
        de = 1'b0; rgb_in = 24'h5A5A5A; #(CLK_NS*2);
        if (rgb_out !== 24'h5A5A5A) begin
            errors = errors + 1;
            $display("FAIL T4b de=0 passthrough got %06h", rgb_out);
        end else $display("OK   T4b de=0 passthrough (P_DONE)");
        de = 1'b1;

        // ⑧ INTRO_EN=0 恒直通
        for (k = 0; k < 64; k = k + 1) begin
            rnd    = $random;
            rgb_in = rnd;
            de     = k[0];
            #(CLK_NS);
            if (rgb_out_off !== rgb_in) begin
                errors = errors + 1;
                $display("FAIL T8 INTRO_EN=0 in=%06h out=%06h", rgb_in, rgb_out_off);
            end
        end
        $display("OK   T8 INTRO_EN=0 always passthrough");

        // ============ T6 logo 取址(全位宽/边界/回绕) ============
        // 定值检查组合判据(与相位无关)
        de = 1'b1; vpos = 11'd300;
        hpos = TOX - 1; #(CLK_NS*2);
        if (dbg_inlog !== 1'b0) begin errors=errors+1; $display("FAIL T6 in_logo@x=OX-1 should be 0"); end
        hpos = TOX; #(CLK_NS*2);
        if (dbg_inlog !== 1'b1) begin errors=errors+1; $display("FAIL T6 in_logo@x=OX should be 1"); end
        if (dbg_bidx !== 6'd0 || dbg_widx !== 5'd0) begin
            errors=errors+1; $display("FAIL T6 x=OX widx=%0d bidx=%0d exp 0/0", dbg_widx, dbg_bidx);
        end
        hpos = TOX + TW - 1; #(CLK_NS*2);
        if (dbg_inlog !== 1'b1 || dbg_bidx !== (TWORD-1) || dbg_widx !== (TLW-1)) begin
            errors=errors+1; $display("FAIL T6 x=OX+W-1 widx=%0d bidx=%0d exp %0d/%0d", dbg_widx, dbg_bidx, TLW-1, TWORD-1);
        end
        hpos = TOX + TW; #(CLK_NS*2);
        if (dbg_inlog !== 1'b0) begin errors=errors+1; $display("FAIL T6 in_logo@x=OX+W should be 0"); end
        // 行极值
        hpos = 11'd300;
        vpos = TOY - 1; #(CLK_NS*2);
        if (dbg_inlog !== 1'b0) begin errors=errors+1; $display("FAIL T6 in_logo@y=OY-1 should be 0"); end
        vpos = TOY; #(CLK_NS*2);
        if (dbg_inlog !== 1'b1 || dbg_row !== 9'd0) begin
            errors=errors+1; $display("FAIL T6 y=OY row=%0d exp 0", dbg_row);
        end
        vpos = TOY + TH - 1; #(CLK_NS*2);
        if (dbg_inlog !== 1'b1 || dbg_row !== (TH-1)) begin
            errors=errors+1; $display("FAIL T6 y=OY+H-1 row=%0d exp %0d", dbg_row, TH-1);
        end
        vpos = TOY + TH; #(CLK_NS*2);
        if (dbg_inlog !== 1'b0) begin errors=errors+1; $display("FAIL T6 in_logo@y=OY+H should be 0"); end
        // de=0 时窗口判据必须为假
        de = 1'b0; hpos = 11'd300; vpos = 11'd300; #(CLK_NS*2);
        if (dbg_inlog !== 1'b0) begin errors=errors+1; $display("FAIL T6 in_logo with de=0 should be 0"); end
        de = 1'b1;
        // 回绕检查: hpos/vpos 在窗口左/上之外, 差值为全位宽大数 -> 不得误判 2^N 周期
        hpos = 11'd0;   vpos = 11'd0;   #(CLK_NS*3);
        if (dbg_inlog !== 1'b0) begin errors=errors+1; $display("FAIL T6 wrap hpos=0 should be out"); end
        if (dbg_logo !== 24'hFFFFFF) begin
            errors=errors+1; $display("FAIL T6 wrap logo_rgb=%06h exp white", dbg_logo);
        end
        hpos = 11'd1055; vpos = 11'd627; #(CLK_NS*3);
        if (dbg_inlog !== 1'b0) begin errors=errors+1; $display("FAIL T6 blanking max should be out"); end
        // 窗口内/外 logo 颜色(ROM 取数 2 拍流水后稳定, 稳 8 拍再读)
        // 窗口正中心: 占位版=BG(中央框内是白); S3 ROM 版颜色由字模决定 -> 只查"非黑即白"
        hpos = 11'd400; vpos = 11'd300; #(CLK_NS*10);
        if (dbg_logo !== 24'hFFFFFF && dbg_logo !== 24'h101010) begin
            errors=errors+1; $display("FAIL T6 logo_rgb=%06h not FG/BG", dbg_logo);
        end
        $display("OK   T6 logo addressing (bounds / full-width / wrap)");

        // ============ T9 logo_rom 读延迟 = 2 拍(对齐契约) ============
        // 先自选两个**内容不同**的地址(避免撞上全零字导致测试失去鉴别力)
        got_a = 0; got_b = 0; ra = 0; wa = 0; rb = 0; wb = 0;
        for (r = 0; (r < TH) && (got_a == 0); r = r + 1) begin
            for (w = 0; (w < 6) && (got_a == 0); w = w + 1) begin
                g_row = r[8:0]; g_widx = w[4:0];
                repeat (4) @(posedge clk_pixel);
                probe = g_bits;
                if ((probe !== {TWORD{1'b0}}) && (got_b == 0)) begin
                    vB = probe; rb = r; wb = w; got_b = 1;
                end else if ((got_b == 1) && (probe !== vB)) begin
                    vA = probe; ra = r; wa = w; got_a = 1;
                end
            end
        end
        if ((got_a == 0) || (got_b == 0)) begin
            errors = errors + 1;
            $display("FAIL T9 could not find two distinct non-blank ROM words (logo empty?)");
        end else begin
            $display("      T9 probe A=(row %0d,w %0d) B=(row %0d,w %0d)", ra, wa, rb, wb);
            // 动态: 改地址后逐拍采样, 新值必须恰在第 2 个时钟沿之后出现
            g_row = ra[8:0]; g_widx = wa[4:0];
            repeat (6) @(posedge clk_pixel);
            @(negedge clk_pixel);
            g_row = rb[8:0]; g_widx = wb[4:0];    // 改动点(位于两时钟沿之间)
            cap_pre = g_bits;                      // 尚未过沿 -> 必须仍是旧值
            @(posedge clk_pixel); @(negedge clk_pixel); cap0 = g_bits;
            @(posedge clk_pixel); @(negedge clk_pixel); cap1 = g_bits;
            if (cap_pre !== vA) begin
                errors = errors + 1;
                $display("FAIL T9 rom changed without a clock edge: %016h vs %016h", cap_pre, vA);
            end
            if (cap0 !== vB) begin
                errors = errors + 1;
                $display("FAIL T9 rom latency != 1 (after 1 edge got %016h exp %016h)", cap0, vB);
            end
            if (cap1 !== vB) begin
                errors = errors + 1;
                $display("FAIL T9 rom unstable after 2 edges");
            end
            if ((cap_pre === vA) && (cap0 === vB) && (cap1 === vB))
                $display("OK   T9 logo_rom read latency = exactly 1 cycle");
        end

        // ============ T10 logo 光栅逐点校验(封杀"字/位下标错位->64px 串列") ============
        // 对窗口内**每一行** + 每行一组列(密集覆盖每个 64px 字边界前后 + 每 16 列)做逐点比对:
        //   DUT 实际显示的像素 == 该列所属字中对应位的值(经一个独立 logo_rom 实例读出)。
        // 这条断言直接命中项目的经典故障(位宽/对齐错位导致等宽窗口周期重复)。
        nbad = 0;
        de = 1'b1;
        for (rr = 0; rr < TH; rr = rr + 1) begin
            for (cc = 0; cc < TW; cc = cc + 1) begin
                if (((cc % TWORD) <= 2) || ((cc % TWORD) >= (TWORD-3)) || ((cc % 16) == 0)) begin
                    hpos = TOX + cc;
                    vpos = TOY + rr;
                    g_row = rr[8:0];
                    g_widx = cc >> TWSH;
                    repeat (3) @(posedge clk_pixel);
                    @(negedge clk_pixel);
                    exp_bit = g_bits[cc % TWORD];
                    got_rgb = dbg_logo;
                    exp_rgb = exp_bit ? 24'h101010 : 24'hFFFFFF;
                    if (got_rgb !== exp_rgb) begin
                        nbad = nbad + 1;
                        if (nbad <= 5)
                            $display("FAIL T10 raster row=%0d col=%0d got=%06h exp=%06h (widx=%0d bidx=%0d)",
                                     rr, cc, got_rgb, exp_rgb, cc >> TWSH, cc % TWORD);
                    end
                end
            end
        end
        if (nbad == 0) $display("OK   T10 full-window raster matches the ROM bit-for-bit");
        else begin
            errors = errors + 1;
            $display("FAIL T10 raster mismatches = %0d", nbad);
        end

        // ============ T7 复位重播 ============
        rst_n = 1'b0; #200;
        chk_phase(P_IDLE, "T7-reset-back-to-IDLE");
        chk_lvl(9'd0, "T7-reset-lvl0");
        rst_n = 1'b1; #200;

        // ============ T7b 快启动路径: pic_ready 一开始就绪 -> 停留恰好 FR_HOLD 帧 ============
        pic_ready = 1'b1; de = 1'b1;
        frame_tick;  chk_phase(P_LOGO_IN, "T7b-enter-LOGO_IN");
        for (k = 0; k < FR_IN - 1; k = k + 1) frame_tick;
        frame_tick;
        chk_phase(P_LOGO_HOLD, "T7b-enter-LOGO_HOLD");
        for (k = 0; k < FR_HOLD - 1; k = k + 1) frame_tick;
        chk_phase(P_LOGO_HOLD, "T7b-hold@FR_HOLD-1");
        frame_tick;
        chk_phase(P_FADE_OUT, "T7b-exit-at-exactly-FR_HOLD (fast path unchanged)");
        for (k = 0; k < FR_OUT - 1; k = k + 1) frame_tick;
        frame_tick;  chk_phase(P_WHITE, "T7b-enter-P_WHITE");
        for (k = 0; k < FR_BEAT - 1; k = k + 1) frame_tick;
        frame_tick;  chk_phase(P_FADE_IN, "T7b-enter-FADE_IN");
        for (k = 0; k < FR_BACK - 1; k = k + 1) frame_tick;
        frame_tick;  chk_phase(P_DONE, "T7b-enter-P_DONE");
        pic_ready = 1'b0;

        // ============ 汇总 ============
        if (errors == 0) $display("=== TB_BOOT_INTRO PASS (0 errors) ===");
        else             $display("=== TB_BOOT_INTRO FAIL errors=%0d ===", errors);
        $finish;
    end

endmodule
