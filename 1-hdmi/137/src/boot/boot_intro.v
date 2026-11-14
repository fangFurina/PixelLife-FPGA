`timescale 1ns/1ps
/*********************************************************************
 * boot_intro.v -- 36 D01 S2/S3: 开机品牌动画(相位机 + 白场混合 + logo 取址)
 *
 * 职责: 上电立刻输出"白底 logo -> 淡成极淡 logo -> 纯白淡入真图",
 *       动画走完后与 35 基线**逐位等价**(lvl=256 时 rgb_out == rgb_in)。
 *
 * 插入点: 视频链链尾(osd_info -> hdmi_av_encoder 之间), 只做 24bit mux。
 *   一行 mux 天然盖住 OSD(否则开机会看到"亮度/分辨率"信息条压在 logo 上);
 *   坐标取自 osd_info 输出的末级(全位宽), 仍沿用 video_delay 延迟链的末级对齐。
 *
 * 相位机(全部只在 vs 下降沿=帧沿推进 -> 不撕裂/不半帧):
 *   P_IDLE      复位后等首帧                0~1 帧
 *   P_LOGO_IN   白底 logo 淡入              FR_IN   帧
 *   P_LOGO_HOLD 保持 logo 画面              FR_HOLD 帧起步, **再等 pic_ready**
 *   P_FADE_OUT  logo -> 极淡 logo(GHOST_LVL) FR_OUT 帧
 *   P_WHITE     白场/幽灵节拍(固定)          FR_BEAT 帧
 *   P_FADE_IN   幽灵 -> 真图                FR_BACK 帧
 *   P_DONE      rgb_out = rgb_in            ——   (KEY1=rst_n 复位 -> 回 P_IDLE 重播)
 *
 * ★ 为什么 P_LOGO_HOLD 要等 pic_ready(D01 上板实测后的改法) ★
 *   实测同一块板连续复位, "首帧写完"时刻是**双峰**的: 907/6904/904/6896/6883 ms
 *   (快的那次是 bmp_read 抢先读到第一张图; 慢的那次 WAV 扫描抢到 SD 总线、扫完没有
 *    任何东西重新触发 bmp_read, 要等自动轮播那一拍才去读 -> 多 6 秒)。
 *   若白场去等 pic_ready, 慢的那次就是"空白一片等 4.6 秒"; 改成**logo 一直留着等**,
 *   同样的等待时长里屏上是品牌 logo 而不是空白, 观感差别很大。
 *   白场退化为固定 FR_BEAT 帧的节拍(保留参考效果里的"白场"节拍但不被拉长)。
 *   坏卡/无合法 BMP(pic_ready 永不到): 停在 logo(不露 SDRAM 垃圾); FR_HOLD_MAX>0 时超时进淡出。
 *
 * ★ GHOST_LVL: 白场期间的 logo 水印强度 ★
 *   0 = 纯白(与方案卡原行为一致); >0 = logo 淡成极淡水印(默认 32/256 ≈ 12%),
 *   于是"等图"期间屏上始终有内容。P_FADE_OUT 的终点与 P_FADE_IN 的起点都取 GHOST_LVL,
 *   相位交界处 lvl 连续 -> 幽灵不会突现/突灭。
 *
 * 白场混合公式(lvl: 0 = 全白, 256 = 原画面逐位直通):
 *   out = 255 - ((255 - src) * lvl >> 8)
 *   lvl=256 => prod = inv<<8 => prod[15:8] = inv => out = 255-inv = src (逐位恒等)
 *   lvl=0   => out = 255 = 纯白
 *   中间位宽 17bit(8x9), 不留截断坑; 3 个乘法 -> +3 DSP。
 *
 * 时钟域: 全部 video_clk(像素域); pic_ready / vs_frame 均为 video 域已同步量,
 *   本模块不引入任何新 CDC。
 *
 * 参数: INTRO_EN=0 时整模块与 mux 常量折叠(做"归因对照 bit"用, 输出恒 = rgb_in)。
 *
 * WORD 必须 = 32: TD 的 BRAM 推断上限是 32bit 宽, 64bit 的 case ROM 会被编成 ~2300 LUT
 * 并拉出一条 30 级组合链(video_clk 只能跑到 26.6MHz) —— 实测 2026-09-10。
 *
 * 编写: 2026-09-10 (36 工程 D01 S2/S3; 21:00 上板反馈后改为 logo 自适应停留 + 幽灵白场)
 *********************************************************************/
module boot_intro #(
    parameter integer W           = 384,        // logo 窗口宽(必须是 WORD 的整数倍)
    parameter integer H           = 297,        // logo 窗口高(由 make_intro_logo.py 产出)
    parameter integer LW          = 12,         // 每行 word 数 = W/WORD
    parameter integer WORD        = 32,         // 每 word 像素数(MUST be 32 -- TD BRAM 推断上限)
    parameter [23:0]  FG_COLOR    = 24'h101010, // 前景(logo)色
    parameter [23:0]  BG_COLOR    = 24'hFFFFFF, // 底色(白)
    parameter integer ORIGIN_X    = 208,        // 居中偏移 = (800-W)/2
    parameter integer ORIGIN_Y    = 151,        // 居中偏移 = (600-H)/2
    parameter integer FR_IN       = 30,         // 淡入帧数   @60Hz
    parameter integer FR_HOLD     = 90,         // logo 最短停留帧数(到点后再等 pic_ready)
    parameter integer FR_OUT      = 24,         // logo -> 幽灵 帧数
    parameter integer FR_BEAT     = 12,         // 白场/幽灵节拍帧数(0 = 不停留)
    parameter integer FR_BACK     = 30,         // 幽灵 -> 真图 帧数
    parameter integer FR_HOLD_MAX = 0,          // logo 自适应停留上限, 0 = 不限(永远等 pic_ready)
    parameter integer GHOST_LVL   = 32,         // 白场 logo 水印强度 0..255, 0 = 纯白
    parameter integer INTRO_EN    = 1           // 0 = 整模块与 mux 常量折叠
)(
    input  wire        clk_pixel,
    input  wire        rst_n,
    input  wire        vs_frame,    // 原始帧同步(与 transition_ctrl 同一 vs_0)
    input  wire        de,          // 视频有效(末级, 已含全部流水延迟)
    input  wire [10:0] hpos,        // 0..799 有效
    input  wire [10:0] vpos,        // 0..599 有效
    input  wire        pic_ready,   // 首帧写完(busy 下落), video 域
    input  wire [23:0] rgb_in,      // 真实画面(已含转场/调参/OSD)
    output wire [23:0] rgb_out,
    output wire intro_done
);

    // ================= 1) 相位编码 + 帧沿 =================
    localparam [2:0] P_IDLE      = 3'd0,
                     P_LOGO_IN   = 3'd1,
                     P_LOGO_HOLD = 3'd2,
                     P_FADE_OUT  = 3'd3,
                     P_WHITE     = 3'd4,
                     P_FADE_IN   = 3'd5,
                     P_DONE      = 3'd6;

    localparam [8:0] LVL_MAX = 9'd256;

    // 编译期常量(避免对 integer 参数做位选, 防 TD/仿真器宽度歧义)
    localparam [15:0] OX16 = ORIGIN_X;
    localparam [15:0] OY16 = ORIGIN_Y;
    localparam integer WSH = (WORD == 32) ? 5 : 6;   // log2(WORD): 每 word 的位移

    // 幽灵水位: 淡出终点 / 白场电平 / 淡入起点 都用它, 保证相位交界 lvl 连续
    localparam integer GL    = (GHOST_LVL > 0) ? ((GHOST_LVL < 256) ? GHOST_LVL : 255) : 0;
    localparam integer GSPAN = 256 - GL;             // 淡出/淡入要走的幅度
    localparam [8:0]   GL9   = GL;

    reg  vs_d;
    always @(posedge clk_pixel or negedge rst_n)
        if (!rst_n) vs_d <= 1'b0;
        else        vs_d <= vs_frame;
    wire vs_tick = vs_d & ~vs_frame;   // 帧沿(与 transition_ctrl 同判据)

    // ================= 2) 斜坡步长(Bresenham, 免除法, 精确到端点) =================
    // 每相位 BASE=SPAN/FR 整步, 余数 REM=SPAN-FR*BASE 用进位累加器摊平:
    // FR 帧后总增量 = FR*BASE + REM = SPAN 整, 相位长度精确为 FR 帧, 端点精确落位。
    //   淡入  span=256   (0     -> 256)
    //   淡出  span=GSPAN (256   -> GL)
    //   入图  span=GSPAN (GL    -> 256)
    localparam integer BASE_IN  = (FR_IN   > 0) ? (256  / FR_IN)  : 256;
    localparam integer REM_IN   = (FR_IN   > 0) ? (256  - FR_IN  * BASE_IN ) : 0;
    localparam integer BASE_OUT = (FR_OUT  > 0) ? (GSPAN / FR_OUT) : GSPAN;
    localparam integer REM_OUT  = (FR_OUT  > 0) ? (GSPAN - FR_OUT * BASE_OUT) : 0;
    localparam integer BASE_BCK = (FR_BACK > 0) ? (GSPAN / FR_BACK) : GSPAN;
    localparam integer REM_BCK  = (FR_BACK > 0) ? (GSPAN - FR_BACK* BASE_BCK) : 0;

    // 余数常量的定宽视图(避免对 integer 参数做位选)
    localparam [8:0]  RIN9  = REM_IN;
    localparam [8:0]  ROUT9 = REM_OUT;
    localparam [8:0]  RBCK9 = REM_BCK;

    reg [2:0]  phase;
    assign intro_done=(INTRO_EN==0) || phase==P_DONE;
    reg [8:0]  lvl;
    reg [15:0] fr;
    reg [8:0]  acc;

    // 上升斜坡(淡入): 0 -> 256
    wire [8:0]  acc_i   = acc + RIN9;
    wire        car_i   = (acc_i >= FR_IN);
    wire [8:0]  acc_i_n = car_i ? (acc_i - FR_IN) : acc_i;
    wire [9:0]  sum_i   = {1'b0, lvl} + (car_i ? (BASE_IN + 1) : BASE_IN);
    wire [8:0]  lvl_i_n = (sum_i > 10'd256) ? LVL_MAX : sum_i[8:0];

    // 下降斜坡(淡出): 256 -> GL
    wire [8:0]  acc_o   = acc + ROUT9;
    wire        car_o   = (acc_o >= FR_OUT);
    wire [8:0]  acc_o_n = car_o ? (acc_o - FR_OUT) : acc_o;
    wire [9:0]  dif_o   = {1'b0, lvl} - (car_o ? (BASE_OUT + 1) : BASE_OUT);
    wire        und_o   = dif_o[9] | (dif_o < {1'b0, GL9});
    wire [8:0]  lvl_o_n = und_o ? GL9 : dif_o[8:0];

    // 上升斜坡(幽灵 -> 真图): GL -> 256
    wire [8:0]  acc_b   = acc + RBCK9;
    wire        car_b   = (acc_b >= FR_BACK);
    wire [8:0]  acc_b_n = car_b ? (acc_b - FR_BACK) : acc_b;
    wire [9:0]  sum_b   = {1'b0, lvl} + (car_b ? (BASE_BCK + 1) : BASE_BCK);
    wire [8:0]  lvl_b_n = (sum_b > 10'd256) ? LVL_MAX : sum_b[8:0];

    // 自适应停留上限(FR_HOLD_MAX=0 时不生效)
    wire hold_to = (FR_HOLD_MAX > 0) && (fr + 16'd1 >= FR_HOLD_MAX);

    // ================= 3) 相位机(只在帧沿推进) =================
    always @(posedge clk_pixel or negedge rst_n) begin
        if (!rst_n) begin
            phase <= P_IDLE;
            lvl   <= 9'd0;          // 复位即白场, 不闪黑
            fr    <= 16'd0;
            acc   <= 9'd0;
        end else if (INTRO_EN == 0) begin
            // 常量折叠: 输出恒 = rgb_in(对照 bit)
            phase <= P_DONE;
            lvl   <= LVL_MAX;
            fr    <= 16'd0;
            acc   <= 9'd0;
        end else if (vs_tick) begin
            case (phase)
                P_IDLE: begin
                    phase <= P_LOGO_IN;
                    fr    <= 16'd0;
                    acc   <= 9'd0;
                    lvl   <= 9'd0;
                end
                P_LOGO_IN: begin
                    if (fr + 16'd1 >= FR_IN) begin
                        phase <= P_LOGO_HOLD;
                        fr    <= 16'd0;
                        acc   <= 9'd0;
                        lvl   <= LVL_MAX;
                    end else begin
                        fr    <= fr + 16'd1;
                        acc   <= acc_i_n;
                        lvl   <= lvl_i_n;
                    end
                end
                P_LOGO_HOLD: begin
                    // 满 FR_HOLD 帧**且**首图就绪才走: 等图期间屏上是 logo, 不是空白
                    if ((fr + 16'd1 >= FR_HOLD) && (pic_ready || hold_to)) begin
                        phase <= P_FADE_OUT;
                        fr    <= 16'd0;
                        acc   <= 9'd0;
                        lvl   <= LVL_MAX;
                    end else begin
                        fr <= fr + 16'd1;
                    end
                end
                P_FADE_OUT: begin
                    if (fr + 16'd1 >= FR_OUT) begin
                        phase <= P_WHITE;
                        fr    <= 16'd0;
                        acc   <= 9'd0;
                        lvl   <= GL9;
                    end else begin
                        fr    <= fr + 16'd1;
                        acc   <= acc_o_n;
                        lvl   <= lvl_o_n;
                    end
                end
                P_WHITE: begin
                    // 固定节拍(不再等图): 参考效果里的"白场"保留, 但不会被拉长
                    if (fr + 16'd1 >= FR_BEAT) begin
                        phase <= P_FADE_IN;
                        fr    <= 16'd0;
                        acc   <= 9'd0;
                        lvl   <= GL9;
                    end else begin
                        fr <= fr + 16'd1;
                    end
                end
                P_FADE_IN: begin
                    if (fr + 16'd1 >= FR_BACK) begin
                        phase <= P_DONE;
                        fr    <= 16'd0;
                        acc   <= 9'd0;
                        lvl   <= LVL_MAX;
                    end else begin
                        fr    <= fr + 16'd1;
                        acc   <= acc_b_n;
                        lvl   <= lvl_b_n;
                    end
                end
                default: phase <= P_DONE;   // P_DONE: 保持, KEY1(rst_n) 才回 P_IDLE
            endcase
        end
    end

    // ================= 4) logo 取址(全位宽) =================
    // 位置/地址运算一律全位宽: 截断会产生 2^N 周期隐性回绕, 画面表现为
    // "等宽窗口周期重复"(本项目历史坑)。
    wire        in_x      = (hpos >= ORIGIN_X) && (hpos < ORIGIN_X + W);
    wire        in_y      = (vpos >= ORIGIN_Y) && (vpos < ORIGIN_Y + H);
    wire        in_logo_c = de & in_x & in_y;
    wire [15:0] lcol_c    = {5'd0, hpos} - OX16;   // 全位宽差, 不截断
    wire [15:0] lrow_c    = {5'd0, vpos} - OY16;
    wire [4:0]  widx_c    = lcol_c[15:WSH];        // /WORD (取低 5 位)
    wire [5:0]  bidx_c    = lcol_c[WSH-1:0];       // 字内位下标(零扩展到 6 位)
    wire [8:0]  row_c     = lrow_c[8:0];

    // 1 拍流水: logo_rom 是固定 1 拍读延迟(端口采地址 -> 下一拍出数据)的同步 ROM,
    // 所以"字内位下标/窗口判据"也必须延迟 1 拍:
    //   bits(t) = ROM(addr(p(t-1))) <-> bidx_d1(t)=bidx(p(t-1)), inl_d1(t)=in_logo(p(t-1))
    // 三者对齐到**同一个源像素**。少一拍/多一拍都会让"字"与"位下标"错位, 表现为
    // 每 64px 一整段列内容串位(本项目历史"等宽窗口周期重复"坑的同源故障)。
    // sim/tb_boot_intro.v 的 T9/T10 用独立 ROM 金样逐点校验这两件事。
    reg [5:0] bidx_d1;
    reg       inl_d1;
    always @(posedge clk_pixel or negedge rst_n) begin
        if (!rst_n) begin bidx_d1 <= 6'd0; inl_d1 <= 1'b0; end
        else        begin bidx_d1 <= bidx_c; inl_d1 <= in_logo_c; end
    end

    // ================= 5) LOGO SOURCE (logo_rom 字模) =================
    // 地址 = row*LW + widx (行按 LW 字紧排)。窗口外强制 0: 与 case 的 default 一起,
    // 保证任何越界/残留地址都返回 0 而不是 X(消费侧虽会门控, 但 X 会污染后面的 mux)。
    wire [11:0] rom_addr_c = in_logo_c ? (({3'd0, row_c} * LW) + {7'd0, widx_c}) : 12'd0;

    wire [WORD-1:0] rom_bits;
    logo_rom #(
        .LW                         (LW                       ),
        .H                          (H                        ),
        .WORD                       (WORD                     )
    ) u_logo_rom (
        .clk                        (clk_pixel                ),
        .addr                       (rom_addr_c               ),
        .bits                       (rom_bits                 )
    );
    wire rom_bit = rom_bits[bidx_d1];

    wire [23:0] logo_rgb_c = (inl_d1 & rom_bit) ? FG_COLOR : BG_COLOR;

    // ★ 打拍切断链尾长路径(2026-09-10 晚实测) ★
    // 不加这一级时, 综合后的次关键路径是
    //   logo_rom 输出寄存器 -> 位选择(32:1 mux) -> logo_rgb -> src_rgb mux
    //   -> (255-src) -> 3 个 MULT18 -> (255-x) -> HDMI 编码器内部累加器
    // 共 19 级 / 40MHz 差 0.34ns, 8 个 seed 全违例(见 run_td/seedscan_36intro_s3b.txt)。
    // 这一级把"位选择 + logo_rgb"从该路径上摘掉(路径 1 到本寄存器结束, 路径 2 从本寄存器起),
    // 代价极小且**不可见**: logo 相位里画面是静止的, 整体晚 1 拍等于右移 1 像素;
    // 且 (P_FADE_IN/P_DONE) 期间 src_logo=0, 走的是 rgb_in 原通路, 与延迟无关。
    // 注意: de=0 恒直通, 消隐/数据岛一行不受影响。
    reg [23:0] logo_q;
    always @(posedge clk_pixel or negedge rst_n)
        if (!rst_n) logo_q <= BG_COLOR;
        else        logo_q <= logo_rgb_c;

    wire [23:0] logo_rgb = logo_q;

    // ================= 6) 白场混合 + 链尾 mux =================
    // src: logo 相位期间取 logo 画面(含幽灵), 其余(P_FADE_IN/P_DONE)取真实画面。
    wire        src_logo = (phase <= P_WHITE);
    wire [23:0] src_rgb  = src_logo ? logo_rgb : rgb_in;

    wire [8:0]  inv_r = 9'd255 - {1'b0, src_rgb[23:16]};
    wire [8:0]  inv_g = 9'd255 - {1'b0, src_rgb[15:8]};
    wire [8:0]  inv_b = 9'd255 - {1'b0, src_rgb[7:0]};
    wire [17:0] prd_r = inv_r * lvl;
    wire [17:0] prd_g = inv_g * lvl;
    wire [17:0] prd_b = inv_b * lvl;
    wire [23:0] mixed = { 8'd255 - prd_r[15:8],
                          8'd255 - prd_g[15:8],
                          8'd255 - prd_b[15:8] };

    // de=0(消隐/数据岛窗口)恒直通: 消隐区与基线逐位一致, 不动数据岛。
    assign rgb_out = ((INTRO_EN != 0) && de) ? mixed : rgb_in;

endmodule
