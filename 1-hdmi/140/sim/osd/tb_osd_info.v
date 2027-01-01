`timescale 1ns/1ps
// tb_osd_info.v -- E4 信息条 OSD 逐像素比对 (v2.6.1: 无条带/金黄色/2x 放大/含"分辨率"前缀)
// oracle: TB 侧独立实现"字符映射规约"(亮/度/对比度/分辨率/数字/× 的 21 格 32px 排布)
// + 2 拍延迟模型, 与 RTL 逐像素比对 (带外直通/金色字 4px 加粗/七路 2 拍对齐); 两个场景:
//   A: 亮5 对5 640x480 (默认)   B: 亮7 对3 640x480 (调参后)
// P6 自适应配色场景 (帧序驱动, vs 脉冲出帧节拍): TB 侧独立镜像"占比+迟滞+4帧确认"
// 决策 oracle, 每帧核对 dut.ac_cnt(计数逐位相等)/dut.ac_mode(决策一致), 全程逐像素
// 比对文字颜色 (mode=1 深蓝 0000FF / mode=0 金 FFD700):
//   P1 上电亮图首帧单阈值定蓝   P2 连续4暗票第4帧提交翻金   P3 迟滞带保持+带帧打断连击
//   P4 亮暗交替不翻转           P5 luma 边界 (灰160不计/灰161计)   P6 随机内容计数等价 fuzz
// 79-a1-05 B 组: 右上角模式徽章(图像/音频)独立 oracle, en_badge 默认 0 保既有场景。
// 90-a3: 字模 oracle 换原生 24x24 (镜像=sim/osd/font_rom_info_comb.v, 生成器同源);
//   模型删 1.5x 采样与运行时加粗, 取字 addr=slot*24+row, 期望位=p_rom[23-px]。
//   场景/判据/覆盖面(A/B 两档+P1~P6+L1~L3+E1+B1~B4)全部保持不变。
// 采样时序: 驱动输入 -> #1 组合稳定并采样模型 -> @(posedge) -> #1 比对(期望=f(上一拍组合)).
module tb_osd_info #(parameter LINE2 = 0);
// 61-S2: LINE2 默认 0 -- 既有全部场景(A/B 两档逐像素 + P1~P6)对照第一行
// 行为逐位不变; OI2 组以 -GLINE2=1 跑第二行比对外加"统计窗不被污染"护栏(L1)。
    reg clk = 0, rst_n = 0;
    always #12.5 clk = ~clk;   // 40 MHz

    reg  [3:0]  bright_lvl = 5, contrast_lvl = 5;
    reg  [15:0] img_width = 640, img_height = 480;
    // 61-S2 第二行准静态激励(默认全 0: 图像模式 图0 态0 错00)
    reg         mode_audio = 0;
    reg  [3:0]  img_idx = 4'd0;
    reg  [2:0]  trk_idx = 3'd0;
    reg  [3:0]  img_state = 4'd0;
    reg  [2:0]  aud_state_i = 3'd0;
    reg  [7:0]  aud_err_i = 8'd0;
    reg         hs_in = 0, vs_in = 0, de_in = 0;
    reg  [10:0] hpos_in = 0, vpos_in = 0;
    reg  [23:0] rgb_in = 0;
    reg         en = 1;      // 76-a1: 1 = 正常叠加(既有全部场景不变) / 0 = 位精确直通
    reg         en_badge = 0; // 79-a1-05: 右上角模式徽章(默认 0=既有场景逐位不动)
    reg  carousel_manual = 0; // 79-a1-07: 徽章第二行 轮播状态(默认 0=自动切换)
    wire        hs_out, vs_out, de_out;
    wire [10:0] hpos_out, vpos_out;
    wire [23:0] rgb_out;

    osd_info #(.AUTO_COLOR(1), .LINE2(LINE2)) dut(
        .clk_pixel(clk), .rst_n(rst_n), .en(en), .en_badge(en_badge), .carousel_manual(carousel_manual),
        .mode_audio(mode_audio), .img_idx(img_idx), .trk_idx(trk_idx),
        .img_state(img_state), .aud_state_i(aud_state_i), .aud_err_i(aud_err_i),
        .bright_lvl(bright_lvl), .contrast_lvl(contrast_lvl),
        .img_width(img_width), .img_height(img_height),
        .hs_in(hs_in), .vs_in(vs_in), .de_in(de_in),
        .hpos_in(hpos_in), .vpos_in(vpos_in), .rgb_in(rgb_in),
        .hs_out(hs_out), .vs_out(vs_out), .de_out(de_out),
        .hpos_out(hpos_out), .vpos_out(vpos_out), .rgb_out(rgb_out)
    );

    integer errors = 0;

    localparam [23:0] GOLD = 24'hFFD700;
    localparam [23:0] BLUE = 24'h0000FF;

    // ---- P6 oracle state (independent mirror of the auto-colour policy) ----
    reg        chk_en = 1;      // compare gate (off across re-resets while TB/DUT resync)
    integer    p6_phase = 0;
    reg        exp_mode = 0;    // 0 gold / 1 blue
    reg        exp_init = 0;
    reg        exp_dir  = 0;    // current streak direction (1 = bright vote)
    reg [1:0]  exp_len  = 0;    // consecutive same-direction votes before this one
    reg [13:0] exp_cnt  = 0;    // TB-side bright-pixel count of the current frame
    reg [10:0] fh, fv;
    reg [13:0] wi;
    reg [23:0] frgb;

    // ---- 字模 ROM 参考 (90-a3: 独立镜像文件 sim/osd/font_rom_info_comb.v, 数据
    //      同源于生成器; 映射规约/窗口/流水模型独立于 RTL). 原生 24x24:
    //      取字 addr = slot*24+row, 列/行 = 单元内坐标本身, 无 1.5x 采样, 无运行时加粗. ----
    wire [23:0] rom_comb;
    wire        r2_w   = (LINE2 != 0) && (vpos_in >= 11'd40) && (vpos_in < 11'd64);
    wire [10:0] qh_w   = hpos_in - 11'd8;
    wire [10:0] qv_w   = r2_w ? (vpos_in - 11'd40) : (vpos_in - 11'd8);
    wire [4:0]  pw_w   = qh_w % 10'd24;   // 0..23 within cell
    wire [4:0]  pv_w   = qv_w % 10'd24;   // 0..23 within cell
    wire [5:0]  slot_w = r2_w ? slot_map2(qh_w / 10'd24) : slot_map(qh_w / 10'd24);
    wire [9:0]  rom_addr_w = {slot_w, 4'b0} + {slot_w, 3'b0} + {5'd0, pv_w};
    font_rom_info_comb u_rom(.addr(rom_addr_w), .glyph(rom_comb));

    // 79-a1-05/07 badge oracle (独立于 RTL 的窗口/取字规约, 同源 ROM 数据;
    // 仿真用 / % —— RTL 侧才是魔数). 24px cells: 行1 x744..792/y8..32 (模式),
    // 行2 x696..792/y32..56 (轮播).
    wire        bw_w  = de_in && (vpos_in >= 11'd8) && (vpos_in < 11'd32)
                             && (hpos_in >= 11'd744) && (hpos_in < 11'd792);
    wire [10:0] bqh_w = hpos_in - 11'd744;
    wire [4:0]  bcol_w = bqh_w / 10'd24;               // 0..1
    wire [4:0]  bpx_w = bqh_w % 10'd24;                // 90-a3: native col 0..23
    wire [4:0]  brow_w = (vpos_in - 11'd8) % 10'd24;   // 90-a3: native row 0..23
    wire [5:0]  bslot_w = mode_audio ? (bcol_w[0] ? 6'd30 : 6'd29)
                                     : (bcol_w[0] ? 6'd28 : 6'd18);
    wire [23:0] brom_w;
    font_rom_info_comb u_rom_badge(
        .addr({bslot_w, 4'b0} + {bslot_w, 3'b0} + {5'd0, brow_w}), .glyph(brom_w));
    // 行2 oracle (轮播, 专用 ROM 同源)
    wire        bw2_w  = de_in && (vpos_in >= 11'd32) && (vpos_in < 11'd56)
                             && (hpos_in >= 11'd696) && (hpos_in < 11'd792);
    wire [10:0] bqh2_w = hpos_in - 11'd696;
    wire [4:0]  bcol2_w = bqh2_w / 10'd24;             // 0..3
    wire [4:0]  bpx2_w = bqh2_w % 10'd24;              // 90-a3: native col 0..23
    wire [4:0]  brow2_w = (vpos_in - 11'd32) % 10'd24; // 90-a3: native row 0..23
    wire [5:0]  bslot2_w = carousel_manual
        ? (bcol2_w == 0 ? 6'd36 : bcol2_w == 1 ? 6'd33 : bcol2_w == 2 ? 6'd34 : 6'd35)
        : (bcol2_w == 0 ? 6'd32 : bcol2_w == 1 ? 6'd33 : bcol2_w == 2 ? 6'd34 : 6'd35);
    wire [23:0] brom2_w;
    font_rom_info_comb u_rom_carousel(
        .addr({bslot2_w, 4'b0} + {bslot2_w, 3'b0} + {5'd0, brow2_w}), .glyph(brom2_w));
    integer gold_cnt; initial gold_cnt = 0;

    function [5:0] dslot; input [3:0] d; begin
        case (d)
            4'd0: dslot = 6'd5;  4'd1: dslot = 6'd6;  4'd2: dslot = 6'd7;
            4'd3: dslot = 6'd8;  4'd4: dslot = 6'd9;  4'd5: dslot = 6'd10;
            4'd6: dslot = 6'd11; 4'd7: dslot = 6'd12; 4'd8: dslot = 6'd13;
            default: dslot = 6'd14;
        endcase
    end endfunction

    // 61-S2: hex 0..F -> slot (0..9 复用 5..14, A..F = 22..27)
    function [5:0] hslotf; input [3:0] d; begin
        case (d)
            4'd0: hslotf = 6'd5;  4'd1: hslotf = 6'd6;  4'd2: hslotf = 6'd7;
            4'd3: hslotf = 6'd8;  4'd4: hslotf = 6'd9;  4'd5: hslotf = 6'd10;
            4'd6: hslotf = 6'd11; 4'd7: hslotf = 6'd12; 4'd8: hslotf = 6'd13;
            4'd9: hslotf = 6'd14;
            4'ha: hslotf = 6'd22; 4'hb: hslotf = 6'd23; 4'hc: hslotf = 6'd24;
            4'hd: hslotf = 6'd25; 4'he: hslotf = 6'd26;
            default: hslotf = 6'd27;
        endcase
    end endfunction

    // 61-S2 第二行规约: "图NN 态S 错EE" / "曲T 态S 错EE" (11 格)
    function [5:0] slot_map2; input [5:0] col;
        reg [3:0] iv, sv;
        begin
            iv = mode_audio ? {1'b0, trk_idx} : img_idx;
            sv = mode_audio ? {1'b0, aud_state_i} : img_state;
            case (col)
                6'd0:    slot_map2 = mode_audio ? 5'd19 : 5'd18;
                6'd1:    slot_map2 = hslotf(iv);
                6'd2:    slot_map2 = 6'd31;
                6'd3:    slot_map2 = 6'd20;
                6'd4:    slot_map2 = hslotf(sv);
                6'd5:    slot_map2 = 6'd31;
                6'd6:    slot_map2 = 6'd21;
                6'd7:    slot_map2 = hslotf(aud_err_i[7:4]);
                6'd8:    slot_map2 = hslotf(aud_err_i[3:0]);
                default: slot_map2 = 6'd31;
            endcase
        end
    endfunction

    // 字符映射规约: "亮度BB 对比度CC 分辨率WWWxHHH", BB/CC=档位(0..10,十位前导零), WWW/HHH=分辨率
    function [5:0] slot_map; input [5:0] col;
        reg b10, c10; reg [3:0] bu, cu;
        begin
            b10 = (bright_lvl >= 4'd10); c10 = (contrast_lvl >= 4'd10);
            bu = b10 ? (bright_lvl - 4'd10) : bright_lvl;
            cu = c10 ? (contrast_lvl - 4'd10) : contrast_lvl;
            case (col)
                6'd0:  slot_map = 6'd0;
                6'd1:  slot_map = 6'd1;
                6'd2:  slot_map = b10 ? 5'd6 : 5'd5;
                6'd3:  slot_map = dslot(bu);
                6'd4:  slot_map = 6'd31;
                6'd5:  slot_map = 6'd2;
                6'd6:  slot_map = 6'd3;
                6'd7:  slot_map = 6'd1;
                6'd8:  slot_map = c10 ? 5'd6 : 5'd5;
                6'd9:  slot_map = dslot(cu);
                6'd10: slot_map = 6'd31;
                6'd11: slot_map = 6'd15;   // FEN
                6'd12: slot_map = 6'd16;   // BIAN
                6'd13: slot_map = 6'd17;   // LV
                6'd14: slot_map = dslot(img_width / 16'd100);
                6'd15: slot_map = dslot((img_width / 16'd10) % 16'd10);
                6'd16: slot_map = dslot(img_width % 16'd10);
                6'd17: slot_map = 6'd4;    // MULT 'x'
                6'd18: slot_map = dslot(img_height / 16'd100);
                6'd19: slot_map = dslot((img_height / 16'd10) % 16'd10);
                6'd20: slot_map = dslot(img_height % 16'd10);
                default: slot_map = 6'd31;
            endcase
        end
    endfunction

    // ---- 2 拍延迟模型: c_*=当前输入组合值(沿前采样), p_*=上一拍的 c_*; 期望输出=f(p_*) ----
    reg        c_glyph, c_text, p_glyph, p_text;
    reg [4:0]  c_px, p_px;
    reg [23:0] c_rom, p_rom;
    reg [23:0] c_rgb, p_rgb;
    reg        c_hs, c_vs, c_de, p_hs, p_vs, p_de;
    reg [10:0] c_h, c_v, p_h, p_v;
    reg        on;
    reg [23:0] exp_rgb;

    task sample_comb; begin
        c_glyph = de_in && (((vpos_in >= 11'd8) && (vpos_in < 11'd32)) ||
                            ((LINE2 != 0) && (vpos_in >= 11'd40) && (vpos_in < 11'd64)));
        c_text  = en && de_in && (hpos_in >= 11'd8)  && (hpos_in < 11'd512);
        c_px    = pw_w;
        c_rom   = rom_comb;
        c_rgb   = rgb_in;
        c_hs    = hs_in;  c_vs = vs_in;  c_de = de_in;
        c_h     = hpos_in; c_v = vpos_in;
    end endtask

    // ---- P6: exact integer Rec.601 luma, same shift-add form as the RTL ----
    function [7:0] y601; input [23:0] rgb;
        reg [7:0] r, g, b;
        reg [15:0] y;
        begin
            r = rgb[23:16]; g = rgb[15:8]; b = rgb[7:0];
            y = ({2'b0, r, 6'b0} + {5'b0, r, 3'b0} + {6'b0, r, 2'b0} + {8'b0, r})
              + ({1'b0, g, 7'b0} + {4'b0, g, 4'b0} + {6'b0, g, 2'b0} + {7'b0, g, 1'b0})
              + ({4'b0, b, 4'b0} + {5'b0, b, 3'b0} + {6'b0, b, 2'b0} + {8'b0, b});
            y601 = y[15:8];
        end
    endfunction

    // ---- P6: frame-end decision oracle (mirror of the RTL policy, old-value
    //      semantics exactly as the RTL non-blocking assignments) ----
    task oracle_frame_end; input [13:0] fc;
        reg vb, vd, ob_same, ob_len3;
        begin
            vb = (fc > 14'd6048);
            vd = (fc < 14'd4234);
            if (!exp_init) begin
                exp_mode = vb;              // frame 1: single 50% threshold
                exp_init = 1'b1;
                exp_len  = 2'd0;
            end else if (vb || vd) begin
                ob_same = (vb == exp_dir);
                ob_len3 = (exp_len == 2'd3);
                if (!ob_same) begin
                    exp_dir = vb;
                    exp_len = 2'd1;
                end else if (!ob_len3)
                    exp_len = exp_len + 2'd1;
                if ((vb != exp_mode) && ob_same && ob_len3) begin
                    exp_mode = vb;          // 4th consecutive same-direction vote
                    exp_len  = 2'd0;
                end
            end else
                exp_len = 2'd0;             // hysteresis band breaks the streak
        end
    endtask

    // ---- P6: single-pixel drive + 2-late model sample + per-pixel compare.
    //      Same drive/sample/compare pattern as the scenarios below, with the
    //      expected text colour following exp_mode (blue/gold). ----
    task px_step;
        input        t_de;
        input [10:0] t_h;
        input [10:0] t_v;
        input [23:0] t_rgb;
        begin
            de_in = t_de; hpos_in = t_h; vpos_in = t_v; rgb_in = t_rgb;
            #1;
            p_glyph = c_glyph; p_text = c_text;
            p_px = c_px; p_rom = c_rom; p_rgb = c_rgb;
            p_hs = c_hs; p_vs = c_vs; p_de = c_de; p_h = c_h; p_v = c_v;
            sample_comb;
            @(posedge clk); #1;
            on = p_glyph && p_text && p_rom[5'd23 - p_px];
            exp_rgb = on ? (exp_mode ? BLUE : GOLD) : p_rgb;
            if (chk_en) begin
                if (rgb_out !== exp_rgb) begin
                    errors = errors + 1;
                    if (errors <= 20)
                        $display("FAIL p6rgb ph=%0d h=%0d v=%0d got=%h exp=%h m=%b",
                                 p6_phase, t_h, t_v, rgb_out, exp_rgb, exp_mode);
                end
                if (hs_out !== p_hs || vs_out !== p_vs || de_out !== p_de ||
                    hpos_out !== p_h || vpos_out !== p_v) begin
                    errors = errors + 1;
                    if (errors <= 20)
                        $display("FAIL p6sync ph=%0d h=%0d v=%0d", p6_phase, t_h, t_v);
                end
            end
        end
    endtask

    // ---- P6: one fast frame (42 rows x 821 px + vs pulse). Window rows 8..31,
    //      cols 8..511 carry the stimulus; exp_cnt tallies bright px with the
    //      same luma formula; checks counter equality pre-vs and mode equality
    //      post-vs against the independent oracle. ----
    task drive_frame;
        input [13:0] fill_k;    // kind 0: window px [0, fill_k) white, rest black
        input [1:0]  kind;      // 0 = k-fill / 1 = constant cval / 2 = random
        input [23:0] cval;
        reg          inwin;
        begin
            exp_cnt = 0;
            for (fv = 0; fv < 42; fv = fv + 1) begin
                for (fh = 0; fh <= 820; fh = fh + 1) begin
                    inwin = (fv >= 8) && (fv < 32) && (fh >= 8) && (fh < 512);
                    if (inwin) begin
                        wi = (fv - 8) * 504 + (fh - 8);
                        case (kind)
                            2'd1:    frgb = cval;
                            2'd2:    frgb = $random;
                            default: frgb = (wi < fill_k) ? 24'hFFFFFF : 24'h000000;
                        endcase
                        if (y601(frgb) > 8'd160)
                            exp_cnt = exp_cnt + 14'd1;
                    end else
                        frgb = 24'h000000;
                    px_step((fh <= 799), fh, fv, frgb);
                end
            end
            // whole window counted, no vs fall yet -> exact counter equality
            if (dut.ac_cnt !== exp_cnt) begin
                errors = errors + 1;
                if (errors <= 20)
                    $display("FAIL p6cnt ph=%0d got=%0d exp=%0d", p6_phase, dut.ac_cnt, exp_cnt);
            end
            // vsync pulse: the decision commits on the vs-low edge (vs_d & ~vs)
            px_step(1'b0, 11'd800, 11'd600, 24'h0);
            vs_in = 1;  px_step(1'b0, 11'd801, 11'd601, 24'h0);
                        px_step(1'b0, 11'd802, 11'd602, 24'h0);
            vs_in = 0;  px_step(1'b0, 11'd803, 11'd603, 24'h0);
                        px_step(1'b0, 11'd804, 11'd604, 24'h0);
                        px_step(1'b0, 11'd805, 11'd605, 24'h0);
            oracle_frame_end(exp_cnt);
            if (dut.ac_mode !== exp_mode) begin
                errors = errors + 1;
                if (errors <= 20)
                    $display("FAIL p6mode ph=%0d got=%b exp=%b cnt=%0d",
                             p6_phase, dut.ac_mode, exp_mode, exp_cnt);
            end
        end
    endtask

    // re-reset helper: sync TB model to the documented reset state, refill the
    // pipeline with compare gated off, then resume checking
    task p6_reset;
        begin
            rst_n = 0;
            exp_mode = 0; exp_init = 0; exp_dir = 0; exp_len = 0;
            chk_en = 0;
            px_step(1'b0, 11'd0, 11'd0, 24'h0);
            px_step(1'b0, 11'd1, 11'd0, 24'h0);
            rst_n = 1;
            px_step(1'b0, 11'd2, 11'd0, 24'h0);
            px_step(1'b0, 11'd3, 11'd0, 24'h0);
            px_step(1'b0, 11'd4, 11'd0, 24'h0);
            px_step(1'b0, 11'd5, 11'd0, 24'h0);
            chk_en = 1;
        end
    endtask

    // 61-S2: 区域扫描(第二行比对; 复用主循环的 2 拍延迟模型与逐像素比对)
    task scan_region;
        input [10:0] v0, v1, h0, h1;
        integer vv, hh;
        begin
            for (vv = v0; vv < v1; vv = vv + 1) begin
                for (hh = h0; hh < h1; hh = hh + 1) begin
                    de_in = (hh <= 799);
                    hpos_in = hh; vpos_in = vv;
                    rgb_in = {hh[7:0], vv[7:0], hh[3:0], vv[3:0]};
                    #1;
                    p_glyph = c_glyph; p_text = c_text;
                    p_px = c_px; p_rom = c_rom; p_rgb = c_rgb;
                    p_hs = c_hs; p_vs = c_vs; p_de = c_de; p_h = c_h; p_v = c_v;
                    sample_comb;
                    @(posedge clk); #1;
                    on = p_glyph && p_text && p_rom[5'd23 - p_px];
                    exp_rgb = on ? (exp_mode ? BLUE : GOLD) : p_rgb;
                    if (rgb_out !== exp_rgb) begin
                        errors = errors + 1;
                        if (errors <= 20)
                            $display("FAIL L rgb v=%0d h=%0d got=%h exp=%h",
                                     vv, hh, rgb_out, exp_rgb);
                    end
                end
            end
        end
    endtask

    // 79-a1-05/07: 右上角徽章双行区域扫描(v 0..60 x h 690..812, 窗口+边距)。
    // 行1=模式徽章(v 8..31, h 744..791), 行2=轮播徽章(v 32..55, h 696..791),
    // 24px 格与左上角信息条同大(1.5x 采样, 仿真用 / %)。
    // 期望 = 2 拍前模型: 金色加粗字 | 直通(79-a1-06 去底板); gold_cnt 累计金字像素
    // 防"全空白也通过"。
    task badge_scan; input count_gold;
        integer vv, hh;
        reg c_bw1, p_bw1, c_bw2, p_bw2, onb;
        reg [4:0] c_bpx1, p_bpx1, c_bpx2, p_bpx2;
        reg [23:0] c_brom1, p_brom1, c_brom2, p_brom2;
        reg [23:0] c_rgb2, p_rgb2, expb;
        reg c_de2, p_de2; reg [10:0] c_h2, p_h2, c_v2, p_v2;
        begin
            // 热身 3 拍(不比对): 任务局部 reg 为静态存储且 RTL 流水线带着上一
            // 段的 stage1 残留, 先喂几拍让模型与流水线重新对齐。
            for (hh = 690; hh <= 692; hh = hh + 1) begin
                de_in = 1; hpos_in = hh; vpos_in = 0; rgb_in = 24'h0;
                #1;
                c_bw1 = en_badge && bw_w;  c_bpx1 = bpx_w;  c_brom1 = brom_w;
                c_bw2 = en_badge && bw2_w; c_bpx2 = bpx2_w; c_brom2 = brom2_w;
                c_rgb2 = rgb_in; c_de2 = de_in; c_h2 = hpos_in; c_v2 = vpos_in;
                @(posedge clk); #1;
                p_bw1 = c_bw1; p_bpx1 = c_bpx1; p_brom1 = c_brom1;
                p_bw2 = c_bw2; p_bpx2 = c_bpx2; p_brom2 = c_brom2;
                p_rgb2 = c_rgb2; p_de2 = c_de2; p_h2 = c_h2; p_v2 = c_v2;
            end
            for (vv = 0; vv < 61; vv = vv + 1) begin
                for (hh = 690; hh <= 812; hh = hh + 1) begin
                    de_in = (hh <= 799); hpos_in = hh; vpos_in = vv;
                    rgb_in = {hh[7:0], vv[7:0], hh[3:0], vv[3:0]};
                    #1;
                    c_bw1 = en_badge && bw_w;  c_bpx1 = bpx_w;  c_brom1 = brom_w;
                    c_bw2 = en_badge && bw2_w; c_bpx2 = bpx2_w; c_brom2 = brom2_w;
                    c_rgb2 = rgb_in; c_de2 = de_in; c_h2 = hpos_in; c_v2 = vpos_in;
                    @(posedge clk); #1;
                    onb = (p_bw1 && p_brom1[5'd23 - p_bpx1]);
                    onb = onb || (p_bw2 && p_brom2[5'd23 - p_bpx2]);
                    expb = onb ? GOLD : p_rgb2;
                    if (count_gold && onb) gold_cnt = gold_cnt + 1;
                    if (rgb_out !== expb) begin
                        errors = errors + 1;
                        if (errors <= 20)
                            $display("FAIL B v=%0d h=%0d got=%h exp=%h", vv, hh, rgb_out, expb);
                    end
                    if (de_out !== p_de2 || hpos_out !== p_h2 || vpos_out !== p_v2) begin
                        errors = errors + 1;
                        if (errors <= 20) $display("FAIL Bsync v=%0d h=%0d", vv, hh);
                    end
                    p_bw1 = c_bw1; p_bpx1 = c_bpx1; p_brom1 = c_brom1;
                    p_bw2 = c_bw2; p_bpx2 = c_bpx2; p_brom2 = c_brom2;
                    p_rgb2 = c_rgb2; p_de2 = c_de2; p_h2 = c_h2; p_v2 = c_v2;
                end
            end
        end
    endtask

    integer i, j, h;
    initial begin
        repeat (4) @(posedge clk);
        rst_n = 1;
        c_glyph = 0; c_text = 0; c_px = 0; c_rom = 0; c_rgb = 0;
        c_hs = 0; c_vs = 0; c_de = 0; c_h = 0; c_v = 0;
        p_glyph = 0; p_text = 0; p_px = 0; p_rom = 0; p_rgb = 0;
        p_hs = 0; p_vs = 0; p_de = 0; p_h = 0; p_v = 0;

        for (i = 0; i < 2; i = i + 1) begin
            if (i == 1) begin bright_lvl = 4'd7; contrast_lvl = 4'd3; end
            for (j = 0; j <= 72; j = j + 1) begin : ROWS
                for (h = 0; h <= 820; h = h + 1) begin
                    // 1) 驱动并等组合稳定, 采样本拍组合值
                    de_in = (h <= 799);
                    hpos_in = h;
                    vpos_in = j;
                    rgb_in = {h[7:0], j[7:0], h[3:0], j[3:0]};
                    #1;
                    // prev <- 上一拍组合; cur <- 本拍组合
                    p_glyph = c_glyph; p_text = c_text;
                    p_px = c_px; p_rom = c_rom; p_rgb = c_rgb;
                    p_hs = c_hs; p_vs = c_vs; p_de = c_de; p_h = c_h; p_v = c_v;
                    sample_comb;
                    // 2) 时钟沿 + 输出稳定后比对 (期望 = f(prev))
                    @(posedge clk); #1;
                    on = p_glyph && p_text && p_rom[5'd23 - p_px];
                    exp_rgb = on ? GOLD : p_rgb;    // 无条带: 金字直接叠加在画面上
                    if (rgb_out !== exp_rgb) begin
                        errors = errors + 1;
                        if (errors <= 20)
                            $display("FAIL scn=%0d h=%0d v=%0d got=%h exp=%h",
                                     i, h, j, rgb_out, exp_rgb);
                    end
                    if (hs_out !== p_hs || vs_out !== p_vs || de_out !== p_de ||
                        hpos_out !== p_h || vpos_out !== p_v) begin
                        errors = errors + 1;
                        if (errors <= 20)
                            $display("FAIL sync2 scn=%0d h=%0d v=%0d", i, h, j);
                    end
                end
            end
        end

        // ================= P6 auto-colour scenarios =================
        // fresh reset: DUT + oracle mirror start gold / uninitialised
        p6_phase = 1;
        p6_reset;
        // P1: power-on bright picture -- frame 1 initialises straight to blue,
        //     second frame must render BLUE glyphs (checked per pixel)
        drive_frame(14'd12096, 2'd0, 24'h0);
        drive_frame(14'd12096, 2'd0, 24'h0);

        // P2: switch to a dark picture -- 4 consecutive dark votes, commit on
        //     the 4th (frames 1..4 still render blue, frame 5 renders gold)
        p6_phase = 2;
        drive_frame(14'd0, 2'd0, 24'h0);
        drive_frame(14'd0, 2'd0, 24'h0);
        drive_frame(14'd0, 2'd0, 24'h0);
        drive_frame(14'd0, 2'd0, 24'h0);
        drive_frame(14'd0, 2'd0, 24'h0);

        // P3: hysteresis band (5000/12096 = 41%) holds gold; a band frame
        //     breaks the confirm streak -- 3 bright + band + 3 bright must NOT
        //     flip, only 4 consecutive bright votes commit
        p6_phase = 3;
        drive_frame(14'd5000, 2'd0, 24'h0);
        drive_frame(14'd12096, 2'd0, 24'h0);
        drive_frame(14'd12096, 2'd0, 24'h0);
        drive_frame(14'd12096, 2'd0, 24'h0);
        drive_frame(14'd5000, 2'd0, 24'h0);
        drive_frame(14'd12096, 2'd0, 24'h0);
        drive_frame(14'd12096, 2'd0, 24'h0);
        drive_frame(14'd12096, 2'd0, 24'h0);
        drive_frame(14'd5000, 2'd0, 24'h0);
        drive_frame(14'd12096, 2'd0, 24'h0);
        drive_frame(14'd12096, 2'd0, 24'h0);
        drive_frame(14'd12096, 2'd0, 24'h0);
        drive_frame(14'd12096, 2'd0, 24'h0);
        drive_frame(14'd12096, 2'd0, 24'h0);

        // P4: bright/dark alternation never accumulates a streak (stays blue)
        p6_phase = 4;
        drive_frame(14'd0, 2'd0, 24'h0);
        drive_frame(14'd12096, 2'd0, 24'h0);
        drive_frame(14'd0, 2'd0, 24'h0);
        drive_frame(14'd12096, 2'd0, 24'h0);
        drive_frame(14'd0, 2'd0, 24'h0);

        // P5: luma boundary -- uniform gray 160 counts 0 (init gold), gray 161
        //     counts the full 12096 (init blue)
        p6_phase = 5;
        p6_reset;
        drive_frame(14'd0, 2'd1, 24'hA0A0A0);
        p6_reset;
        drive_frame(14'd0, 2'd1, 24'hA1A1A1);

        // P6: random window content -- counter must match the TB formula bit
        //     for bit every frame, mode evolution mirrors the oracle
        p6_phase = 6;
        drive_frame(14'd0, 2'd2, 24'h0);
        drive_frame(14'd0, 2'd2, 24'h0);
        drive_frame(14'd0, 2'd2, 24'h0);
        drive_frame(14'd0, 2'd2, 24'h0);
        drive_frame(14'd0, 2'd2, 24'h0);
        drive_frame(14'd0, 2'd2, 24'h0);

        // ================= 61-S2 second-line scenarios (LINE2=1 runs only) ====
        if (LINE2 != 0) begin
            // ---- L1 统计窗不变护栏: 第二行整带全白、第一行窗全黑的一帧,
            //      ac_cnt 必须恒 0(第二行像素不进 AUTO_COLOR 统计)。
            p6_phase = 7;
            exp_cnt = 0;
            for (fv = 0; fv < 70; fv = fv + 1) begin
                for (fh = 0; fh <= 820; fh = fh + 1) begin
                    frgb = ((fv >= 40) && (fv < 64) && (fh >= 8) && (fh < 272))
                           ? 24'hFFFFFF : 24'h000000;
                    px_step((fh <= 799), fh, fv, frgb);
                end
            end
            if (dut.ac_cnt !== 14'd0) begin
                errors = errors + 1;
                $display("FAIL L1 ac_cnt=%0d exp=0 (第二行像素进了统计窗!)", dut.ac_cnt);
            end
            px_step(1'b0, 11'd800, 11'd600, 24'h0);
            vs_in = 1;  px_step(1'b0, 11'd801, 11'd601, 24'h0);
                        px_step(1'b0, 11'd802, 11'd602, 24'h0);
            vs_in = 0;  px_step(1'b0, 11'd803, 11'd603, 24'h0);
                        px_step(1'b0, 11'd804, 11'd604, 24'h0);
                        px_step(1'b0, 11'd805, 11'd605, 24'h0);
            oracle_frame_end(14'd0);
            $display("NOTE L1 done (row2-white frame, ac_cnt must stay 0)");

            // ---- L2 图像模式第二行像素比对(图3 态7 错00, 带边距扫描) ----
            p6_phase = 8;
            mode_audio = 0; img_idx = 4'd3; img_state = 4'd7;
            trk_idx = 3'd0; aud_state_i = 3'd0; aud_err_i = 8'h00;
            scan_region(11'd38, 11'd66, 11'd0, 11'd300);
            $display("NOTE L2 done (image-mode line2)");

            // ---- L3 音频模式(曲2 态3 错45, 十六进制 E 档位在列 8) ----
            p6_phase = 9;
            mode_audio = 1; trk_idx = 3'd2; aud_state_i = 3'd3; aud_err_i = 8'h45;
            scan_region(11'd38, 11'd66, 11'd0, 11'd300);
            mode_audio = 0;
            $display("NOTE L3 done (audio-mode line2)");
        end

        // ================= 76-a1 E1: en 门控 =================
        // en=0 全屏(含两个文字带)必须逐位等于 2 拍前的输入像素; 再逐像素翻转 en,
        // 每拍要么金字要么直通, 无流水残留。
        p6_phase = 10;
        en = 0;
        for (fv = 0; fv < 70; fv = fv + 1)
            for (fh = 0; fh <= 820; fh = fh + 1)
                px_step((fh <= 799), fh, fv, {fh[7:0], fv[7:0], fh[3:0], fv[3:0]});
        for (fv = 6; fv < 66; fv = fv + 1)
            for (fh = 0; fh <= 520; fh = fh + 1) begin
                en = ((fh[0] ^ fv[0]) == 1'b0);
                px_step((fh <= 799), fh, fv, {fh[7:0], fv[7:0], ~fh[7:0], ~fv[7:0]});
            end
        en = 1;
        $display("NOTE E1 done (en=0 passthrough + live toggle)");

        // ============ 79-a1-06/07 B: 徽章双行(模式行+轮播行, 24px 无底板) ==========
        // B1 图像+自动切换: 两行金字逐像素; B2 音频+自动: 行1 换字;
        // B2b 图像+手动切换: 行2 换字; B3 数字 2 总开关关→两行全隐;
        // B4 en_badge=0 直通。
        p6_phase = 11;
        en_badge = 1; mode_audio = 0; carousel_manual = 0;
        gold_cnt = 0; badge_scan(1);
        if (gold_cnt == 0) begin errors = errors + 1; $display("FAIL B1 no gold pixels"); end
        $display("NOTE B1 done (image+auto badge, gold px=%0d)", gold_cnt);
        mode_audio = 1;
        gold_cnt = 0; badge_scan(1);
        if (gold_cnt == 0) begin errors = errors + 1; $display("FAIL B2 no gold pixels"); end
        $display("NOTE B2 done (audio+auto badge, gold px=%0d)", gold_cnt);
        mode_audio = 0; carousel_manual = 1;
        gold_cnt = 0; badge_scan(1);
        if (gold_cnt == 0) begin errors = errors + 1; $display("FAIL B2b no gold pixels"); end
        $display("NOTE B2b done (image+manual badge, gold px=%0d)", gold_cnt);
        en = 0; en_badge = 0; carousel_manual = 0;
        badge_scan(0);
        $display("NOTE B3 done (digit-2 master hides both rows)");
        en = 1; en_badge = 0; mode_audio = 1;
        badge_scan(0);
        $display("NOTE B4 done (en_badge=0 passthrough)");
        mode_audio = 0;

        if (errors == 0) $display("TB_OSD_INFO: ALL PASS");
        else             $display("TB_OSD_INFO: %0d ERRORS", errors);
        $finish;
    end
endmodule

// font_rom_info_comb (TB 字模镜像) 自 90-a3 起独立为 sim/osd/font_rom_info_comb.v,
// 由 _script_logs/font_gen/gen_font24_info_90.py 生成(37 槽 x 24 行 x 24 位)。
