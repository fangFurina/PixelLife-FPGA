`timescale 1ns/1ps
// tb_nn_scale.v -- E3 NN / P3 bilinear write-side scaling oracle, per-pixel.
// NN 回归 (bl=0, 逐位等价旧版): 640x480(5/4) / 800x600(1:1) / 512x384 / 再 640
// 验 fstart 重捕;  P3 双线性 (bl=1): 640x480 全帧逐像素 / 800x600 直通(相位恒 0
// 自动等效 identity) / 512x384 / 512x384 棋盘(0/255 饱和边界, 四邻域含极值) /
// 再 640x480 验 fstart 重捕.
// 62-A1 缩小(2026-09-20): 目标尺寸 tgt_w/tgt_h 运行时驱动(tw/th), 新增 BL 缩小
// 用例 960x720->800x600 / 800x600->400x300 / 960x720->400x300 / 1023x1023->400x300
// (包络极值, 竖向每步 4 回绕) + 回全屏 fstart 重捕; 既有序列 tgt 恒 800x600,
// 期望逐位不变(后向兼容铁证)。
// oracle: NN 期望 = src(floor(tx*sw/tw), floor(ty*sh/th));
//         BL 期望 = 独立闭式 2x2 加权:  sc=(tx*sw)/tw, a6=((tx*sw)%tw)*KA>>10,
//         k=(ty*sh)/th, b6=((ty*sh)%th)*KB>>10, KA=(65536+tw/2)/tw(800->82,400->164),
//         KB=(65536+th/2)/th(600->109,300->218), 逐通道
//         out = blend(blend(top0,top1,a6), blend(bot0,bot1,a6), b6),
//         blend(p0,p1,w) = p0 + floor(((p1-p0)*w + 32)/64)  (floor 除法独立实现,
//         不复用 RTL 的 >>> 语义).  src = enc(x,y) 或 0/FFFFFF 棋盘.
// 约定: 驱动统一 NBA; 函数端口不用 integer、task 无局部声明 (ModelSim 10.6e 限制);
//       TB 整数全部提升到模块级.
module tb_nn_scale;
    reg clk = 0, rst = 1;
    always #10 clk = ~clk;              // 50 MHz, sd 域等价

    reg        fstart = 0;
    reg        bl_en = 0;
    reg [9:0]  src_w = 10'd640, src_h = 10'd480;
    reg [10:0] tgt_w = 11'd800, tgt_h = 11'd600;
    reg        src_en = 0;
    reg [23:0] src_px = 0;
    wire       out_en;
    wire [31:0] out_data;

    nn_scale_write #(.W_SRC(10),.H_SRC(10),.TGT_W(800),.TGT_H(600)) dut(
        .clk(clk), .rst(rst), .fstart(fstart),
        .bl_en(bl_en),
        .src_w(src_w), .src_h(src_h),
        .tgt_w(tgt_w), .tgt_h(tgt_h),
        .src_en(src_en), .src_px(src_px),
        .out_en(out_en), .out_data(out_data)
    );

    integer errors = 0;
    integer tx, ty, collected;
    integer fx, fy, sw, sh;
    integer tw = 800, th = 600;         // 62-A1: 当前帧目标尺寸(oracle 口径)
    integer ka = 82, kb = 109;          // 权重常数(按 tw/th 取整, 与 RTL 两档一致)
    integer tcnt = 480000;              // 本帧目标像素数
    integer frame_no;
    reg     tb_bl = 0;      // 当前帧模式 (与 bl_en 同拍驱动)
    reg     tb_pat = 0;     // 0=enc(x,y) 编码图  1=棋盘 0/FFFFFF

    function [23:0] enc; input [9:0] x; input [9:0] y; begin
        enc = {4'b1010, y, x};
    end endfunction

    function [23:0] srcval; input integer x; input integer y; begin
        if (tb_pat) srcval = (((x + y) & 1) == 1) ? 24'hFFFFFF : 24'h000000;
        else        srcval = enc(x[9:0], y[9:0]);
    end endfunction

    function integer flr64; input integer n; begin
        // floor(n/64), n 可负 (Verilog 的 / 是截断, 不能直接用)
        flr64 = (n - (((n % 64) + 64) % 64)) / 64;
    end endfunction

    function [7:0] blnd; input integer p0v; input integer p1v; input integer w; begin
        blnd = p0v + flr64((p1v - p0v) * w + 32);
    end endfunction

    // 通道抽取: v24 = {4'b1010, y, x} 类 24 位; c=0/1/2 -> R/G/B
    function [7:0] chan; input [23:0] v; input integer c; begin
        if (c == 0) chan = v[23:16];
        else if (c == 1) chan = v[15:8];
        else chan = v[7:0];
    end endfunction

    // 被动逐像素 oracle(读的是 DUT 寄存器输出, 沿前已稳定, 无 NBA 竞态)
    // 注意 out_data={pixel,8'h00}, 像素在 [31:8]
    integer x0c, x1c, y0c, y1c, a6c, b6c, cc;
    reg [7:0] eht, etg, etb, ehr, ebg, ebb;
    reg [23:0] ev_top, ev_bot, ev_out;
    always @(posedge clk) begin
        if (!rst && out_en) begin
            if (!tb_bl) begin
                if (out_data[31:8] !== srcval((tx * src_w) / tw, (ty * src_h) / th)) begin
                    errors = errors + 1;
                    if (errors <= 20)
                        $display("FAIL-NN px#%0d (tx=%0d,ty=%0d) exp=%h got=%h",
                                 collected, tx, ty,
                                 srcval((tx * src_w) / tw, (ty * src_h) / th),
                                 out_data[31:8]);
                end
            end else begin
                x0c = (tx * sw) / tw;
                a6c = (((tx * sw) % tw) * ka) >> 10;
                y0c = (ty * sh) / th;
                b6c = (((ty * sh) % th) * kb) >> 10;
                x1c = (x0c >= sw - 1) ? sw - 1 : x0c + 1;
                y1c = (y0c >= sh - 1) ? sh - 1 : y0c + 1;
                ev_top = srcval(x0c, y0c);
                ev_bot = srcval(x0c, y1c);
                for (cc = 0; cc < 3; cc = cc + 1) begin
                    eht = blnd(chan(ev_top, cc), chan(srcval(x1c, y0c), cc), a6c);
                    ehr = blnd(chan(ev_bot, cc), chan(srcval(x1c, y1c), cc), a6c);
                    ev_out[23 - cc*8 -: 8] = blnd(eht, ehr, b6c);
                end
                if (out_data[31:8] !== ev_out) begin
                    errors = errors + 1;
                    if (errors <= 20)
                        $display("FAIL-BL px#%0d (tx=%0d,ty=%0d) exp=%h got=%h",
                                 collected, tx, ty, ev_out, out_data[31:8]);
                end
            end
            collected = collected + 1;
            tx = tx + 1;
            if (tx == tw) begin tx = 0; ty = ty + 1; end
        end
    end

    // 跑一帧: 先把源尺寸/模式驱到 DUT 输入(fstart 拍采样), 再 fstart;
    // 空跑 3 拍待 frame_active 置位, 然后按 2 周期/像素喂图
    task run_frame; begin
        src_w = sw[9:0]; src_h = sh[9:0];
        tgt_w = tw[10:0]; tgt_h = th[10:0];
        ka = (65536 + tw / 2) / tw;            // 与 RTL 两档常数同式取整
        kb = (65536 + th / 2) / th;
        tcnt = tw * th;
        bl_en = tb_bl;
        @(posedge clk); #1;
        fstart = 1; tx = 0; ty = 0; collected = 0;
        @(posedge clk); #1;
        fstart = 0;
        repeat (3) @(posedge clk);
        #1;
        // 4 周期/像素喂图, 复现真实 SD 节奏(板上每像素 ~48 clk): 架构前提是
        // 加载器一行耗时 > 发射器 rep2 双行(2*TGT_W+2 fetch), 否则 loader 绕回
        // 覆写仍在读的 bank. 4cyc/px 时最窄 512 帧为 2048 > 1602, 安全;
        // BL 模式 3 bank 轮转, 发射器窗口 <=2 行(1606) 仍 < 2048, 安全.
        // 62-A1 缩小: 发射器每目标行 <= tgt_w 拍 << 4*src_w, 恒等 loader 更慢,
        // bl_ready 门保证 loader 不会领先窗口 3 行, 安全性同上.
        for (fy = 0; fy < sh; fy = fy + 1) begin
            for (fx = 0; fx < sw; fx = fx + 1) begin
                src_en <= 1'b1; src_px <= srcval(fx, fy);
                @(posedge clk);
                src_en <= 1'b0;
                @(posedge clk);
                src_en <= 1'b0;
                @(posedge clk);
                src_en <= 1'b0;
                @(posedge clk);
            end
        end
        src_en <= 1'b0;
        wait (collected == tcnt);
        repeat (20) @(posedge clk);
        if (collected != tcnt) begin
            errors = errors + 1;
            $display("FAIL %0dx%0d->%0dx%0d bl=%0d: output count %0d != %0d",
                     sw, sh, tw, th, tb_bl, collected, tcnt);
        end else if (errors == 0) begin
            $display("frame#%0d %0dx%0d->%0dx%0d bl=%0d pat=%0d: %0d px oracle-exact",
                     frame_no, sw, sh, tw, th, tb_bl, tb_pat, collected);
        end
        frame_no = frame_no + 1;
    end endtask

    initial begin
        rst = 1;
        repeat (4) @(posedge clk);
        #1 rst = 0;
        frame_no = 0;
        // ---- NN 回归 (bl=0, 逐位等价旧版; tgt 恒全屏) ----
        tw = 800; th = 600;
        tb_bl = 0; tb_pat = 0;
        sw = 640; sh = 480; run_frame;      // 5/4 放大(含旧版硬编码序列回归)
        sw = 800; sh = 600; run_frame;      // 1:1 直通
        sw = 512; sh = 384; run_frame;      // 25/16 通用档(信封内任意 4:3)
        sw = 640; sh = 480; run_frame;      // fstart 重捕: 800 档后切回仍精确
        // ---- P3 双线性 (bl=1; tgt 恒全屏, 既有序列逐位不变) ----
        tb_bl = 1; tb_pat = 0;
        sw = 640; sh = 480; run_frame;      // 5/4 全帧逐像素
        sw = 800; sh = 600; run_frame;      // 1:1: 相位恒 0 -> 逐位直通(wx=wy=0 => p00)
        sw = 512; sh = 384; run_frame;      // 25/16 通用档
        tb_pat = 1;
        sw = 512; sh = 384; run_frame;      // 棋盘 0/FF: 饱和边界 + 四邻域极值
        tb_pat = 0;
        sw = 640; sh = 480; run_frame;      // fstart 重捕(800 档 BL 后切回)
        // ---- 62-A1: 缩小 (bl=1) ----
        sw = 960; sh = 720; run_frame;      // 0.833x -> 全屏(A2 板验素材档)
        tw = 400; th = 300;
        sw = 800; sh = 600; run_frame;      // 2:1 恰整数 -> 格位
        sw = 960; sh = 720; run_frame;      // 2.4:1 -> 格位
        sw = 1023; sh = 1023; run_frame;    // 包络极值: 竖向每步最多 4 回绕
        tw = 800; th = 600;
        sw = 640; sh = 480; run_frame;      // fstart 重捕: 缩小后切回全屏放大档
        if (errors == 0) $display("TB_NN_SCALE: ALL PASS");
        else             $display("TB_NN_SCALE: %0d ERRORS", errors);
        $finish;
    end

    // 看门狗 1.2s(timescale 1ns, 纯数值; 62-A1 加 5 帧后余量放宽)
    initial begin
        #1200000000;
        $display("TB_NN_SCALE: TIMEOUT (collected=%0d)", collected);
        $finish;
    end
endmodule
