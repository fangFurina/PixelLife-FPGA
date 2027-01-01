// bright_contrast.v -- E4 real-time brightness/contrast adjust (project 17)
// Inserted between grid_mask output and osd_subtitle input (40 MHz pixel domain),
// so the OSD bands/text stay unaffected by the adjustment (opaque overlay drawn
// AFTER this stage). ALL seven signals get the SAME 1-cycle latency -- the same
// uniform-latency contract as av_blend / grid_mask / osd_subtitle.
//
//   contrast  : c   = clamp0_255( ((px-PV)*G) >>> 4 + PV ), G two-segment (see below)
//   brightness: out = GAMMA[lvl](c) -- 256 点/档 Gamma 查表(gamma_rom.v, 方案B v2.9):
//               黑(0)/白(255)两端全档钉死, 只动中间调; lvl5=p1.0 逐位直通。
//               与对比度的区分度: 对比度动"明暗差距"(可削两端), 伽马亮度动"中间调明暗"(不削任何端点)。
// v2.8.3 (方案A, 提升与亮度的感官区分度): PV 128 -> 100。绕中灰 128 时, 亮部为主
// 的图片上对比度+的效果与亮度+几乎重合(中高亮像素两者都 +35~60); 枢轴下移到 100
// 后, 对比度+表现为"亮部上跳、中暗部下沉"(100 以下像素被往下压), 与亮度+的
// "整体平移"肉眼立判。中性档(5,5)仍逐位直通: (px-100)*16>>>4 = px-100 精确。
// 量级复核: 极值 (-100*36=-3600, 155*36=5580) 落 14 位; +100 后 [-125,448] 落 10 位。
// Neutral point: both levels = 5 -> G=16(1.0), B=0 -> bit-exact passthrough.
// v2.6.3 range widened (plan B): gain 0.125x..2.25x, offset +-125 (25/step).
//   G = lvl<5 ? 2*lvl+6 : 4*lvl-4   -> 0.375 0.5 0.625 0.75 0.875 |1.0| 1.25 1.5 1.75 2.0 2.25
//   (integer-slope constraint, neutral 5 stays exactly 1.0x: below-neutral keeps the
//    original 0.125x/step fine control, above-neutral widens to 0.25x/step for the
//    dramatic range the user asked for)
// Levels are quasi-static (debounced key/dip), no intra-frame change expected.
module bright_contrast (
    input  wire        clk_pixel,
    input  wire        rst_n,
    input  wire [3:0]  bright_lvl,    // 0..10, 5 = neutral (offset 0)
    input  wire [3:0]  contrast_lvl,  // 0..10, 5 = neutral (gain 16/16)
    input  wire [23:0] rgb_in,
    input  wire        hs_in,
    input  wire        vs_in,
    input  wire        de_in,
    input  wire [10:0] hpos_in,
    input  wire [10:0] vpos_in,
    output reg  [23:0] rgb_out,
    output reg         hs_out,
    output reg         vs_out,
    output reg         de_out,
    output reg  [10:0] hpos_out,
    output reg  [10:0] vpos_out
);
    function [7:0] sat10; input signed [9:0] v; begin
        if (v < 10'sd0)          sat10 = 8'd0;
        else if (v > 10'sd255)   sat10 = 8'd255;
        else                     sat10 = v[7:0];
    end endfunction

    // gain G = lvl<5 ? 2*lvl+6 : 4*lvl-4, in [2,36]; 36 > +31 -> 必须 7 位有符号
    // (6 位下 32=6'b100000 会被 $signed 读成 -32 —— 本函数第二次踩同类符号位坑)
    wire [6:0] gain7 = (contrast_lvl < 4'd5) ? ({2'b00, contrast_lvl, 1'b0} + 7'd6)
                                             : ({3'b000, contrast_lvl, 2'b00} - 7'd4);
    wire signed [6:0] gain_s = $signed(gain7);
    // v2.9 方案B: 偏移式亮度已撤除, 亮度改为 gamma 查表(见 gamma_rom.v / 十四遗留清单前身)

    // ---- contrast: signed around pivot 100 (v2.8.3), then re-center ----
    wire signed [8:0]  dr = $signed({1'b0, rgb_in[23:16]}) - 9'sd100;  // -100..155
    wire signed [8:0]  dg = $signed({1'b0, rgb_in[15:8]})  - 9'sd100;
    wire signed [8:0]  db = $signed({1'b0, rgb_in[7:0]})   - 9'sd100;
    // 14-bit context: -100*36=-3600 and 155*36=5580 both fit (self-sizing trap avoided)
    wire signed [13:0] pr = dr * gain_s;
    wire signed [13:0] pg = dg * gain_s;
    wire signed [13:0] pb = db * gain_s;
    // signed(pr[13:4]) == pr>>>4; +100 lands in [-125, 448], fits signed 10-bit
    wire signed [9:0] cr = $signed(pr[13:4]) + 10'sd100;
    wire signed [9:0] cg = $signed(pg[13:4]) + 10'sd100;
    wire signed [9:0] cb = $signed(pb[13:4]) + 10'sd100;

    // ---- brightness: gamma LUT (方案B) ----
    // 对比度结果先钳到 8bit 再查表; 表输出按构造落在 0..255, 无需二次钳位。
    // 异步 case ROM, 不引入额外流水级 -> 七路信号统一 1 拍延迟契约不变。
    wire [7:0] cr8 = sat10(cr);
    wire [7:0] cg8 = sat10(cg);
    wire [7:0] cb8 = sat10(cb);
    wire [7:0] gr, gg, gb;
    gamma_rom u_gr(.addr({bright_lvl, cr8}), .data(gr));
    gamma_rom u_gg(.addr({bright_lvl, cg8}), .data(gg));
    gamma_rom u_gb(.addr({bright_lvl, cb8}), .data(gb));

    // ---- uniform 1-cycle latency on ALL outputs (av_blend contract) ----
    always @(posedge clk_pixel or negedge rst_n) begin
        if (!rst_n) begin
            rgb_out  <= 24'd0;
            hs_out   <= 1'b0;
            vs_out   <= 1'b0;
            de_out   <= 1'b0;
            hpos_out <= 11'd0;
            vpos_out <= 11'd0;
        end else begin
            hs_out   <= hs_in;
            vs_out   <= vs_in;
            de_out   <= de_in;
            hpos_out <= hpos_in;
            vpos_out <= vpos_in;
            rgb_out[23:16] <= gr;
            rgb_out[15:8]  <= gg;
            rgb_out[7:0]   <= gb;
        end
    end
endmodule


/*********************************************************************
 * pcm_wave_vis -- 84-A1(rev2, 84_a1_02): PCM 波形条带(寄宿本文件: .al 65 条
 * 全活零死槽, audio_wave_line.v 未登记, 57-H1 摘可视化时随三层一并摘了登记).
 *
 * 数据源 = 桥 tap_*(video_clk 域, 57-H1 悬空, 本层接回即复活)。设计合同:
 *   采样: 单声道 (L+R)>>1 取有符号高 8 位; 2 样本合一有符号点(算术平均)。
 *   翻页: 双页乒乓, 写侧自由跑覆写(内容恒为最新 400 点); 完成判定 = 每页
 *         覆盖计数写满 400(与 pc 起点无关); 显示侧只在 vsync 上升沿交换
 *         已完成页, 任何时刻不写换页沿之后的显示页(换页沿撞写时该写改投
 *         新写页)。
 *   统一采样合同(a1_02, 外审修正): 写 RAM/推进 pc/更新覆盖计数/翻转 ph/
 *     更新 acc 全部在同一拍同一条件下发生(仅门控 samp_strobe)——a1_01 曾把
 *     指针更新额外门控 ~swap_do, 换页沿撞采样时"RAM 已写而指针计数未推进",
 *     序列错位(独立递增序列检查可抓: 页内相邻点差 +4 而非 +2)。
 *   停播: 不用 tap_idle(只盖音频模式空闲, 不盖图像模式停曲); 帧级静音计数,
 *         连续 3 帧无非零样本起每帧读侧右移 1 位衰减, 到 8 隐藏; 重入清
 *         page_valid 立即停画陈旧内容并从 0 重捕获。
 *   渲染: 条带 y[520,548](字幕带之上), 中线 534, 满幅 ±13px 饱和(无乘法),
 *         2px 线宽; 主题三色 12bit(晨光暖金 FC8/雨景浅青 7DC/夜景蓝紫 89F)。
 *   输出流水(a1_02, 外审修正): 组合叠印版把 BRAM 读→计算→叠图→开机画面
 *     →编码器整条链拉进一个 25ns 周期(Max-Level 30, SWNS -4.7~-5.8ns 全违例)。
 *     现改为两级: 读地址取自当前 hpos_in, ram_q 与一级打拍的流信号(_p)对齐,
 *     计算结果与 rgb_p 一并寄存输出——7 信号统一 2 拍延迟, 输出寄存器之后
 *     的下游(focus mux→boot_intro→编码器)与 a0 基线逐位同构。
 *   WAVE_EN=0 折叠为 0 拍组合直通(逐位等价证明用)。
 *********************************************************************/
module pcm_wave_vis #(
    parameter WAVE_EN = 1,
    parameter RAIN_STYLE = 0,
    parameter RAIN_LOOP = 0,
    parameter COLOR_FONT = 0,
    parameter PCM_FRAMES = 1575985
) (
    input  wire                clk_pixel,
    input  wire                rst_n,
    // 采样侧(桥 tap_*: video 域, 48kHz 节拍)
    input  wire                samp_strobe,
    input wire rain_active, input wire poetry_en, input wire poem_sample_valid,
    input  wire signed [15:0]  samp_l,
    input  wire signed [15:0]  samp_r,
    // 主题色选择(顶层 2FF 后的 video 域准静态 2bit)
    input  wire [1:0]          theme_sel,
    // 显示使能(与两个 OSD 层同源: osd_show & ~active_thumbnail)
    input  wire                en,
    // 视频流(统一 2 拍延迟: 时序信号与 rgb 同拍对齐)
    input  wire                hs_in,
    input  wire                vs_in,
    input  wire                de_in,
    input  wire [10:0]         hpos_in,
    input  wire [10:0]         vpos_in,
    input  wire [23:0]         rgb_in,
    output reg                 hs_out,
    output reg                 vs_out,
    output reg                 de_out,
    output reg  [10:0]         hpos_out,
    output reg  [10:0]         vpos_out,
    output reg  [23:0]         rgb_out,
    input wire color_font_read,
    input wire [9:0] color_font_addr,
    output wire [15:0] color_font_row
);
generate
if (WAVE_EN == 0) begin : g_pass
    assign color_font_row=16'd0;
    always @* begin
        hs_out   = hs_in;
        vs_out   = vs_in;
        de_out   = de_in;
        hpos_out = hpos_in;
        vpos_out = vpos_in;
        rgb_out  = rgb_in;
    end
end else begin : g_wave
    wire rain_mode = RAIN_STYLE && (theme_sel==2'd1);
    localparam [10:0] BAND_V0 = 11'd520;   // 条带顶(含)
    localparam [10:0] BAND_V1 = 11'd548;   // 条带底(含; 字幕带 552 起)
    localparam signed [11:0] W_MID = 12'sd534;  // 零点中线(534-13=521 .. 534+13=547)
    wire [8:0] P_LAST = 9'd399;    // 每页 400 点
    localparam [4:0]  MUTE_SAT = 5'd20;    // 静音计数饱和值

    // ---------------- 采样侧: 单声道 -> 有符号 8bit -> 2 样本 1 点 ----------
    wire signed [16:0] lr_sum = samp_l + samp_r;
    wire signed [15:0] mono   = lr_sum[16:1];          // (L+R)>>1, 算术
    wire signed [7:0]  q8     = mono[15:8];            // 有符号高 8 位(>>8)
    wire               q8_nz  = (q8 != 8'sd0);

    reg [3:0] rain_div;
    reg [7:0] rain_peak;
    reg [1:0] theme_d;
    wire theme_changed = RAIN_STYLE && theme_sel!=theme_d;
    wire [7:0] abs_l=samp_l[15] ? -samp_l[15:8] : samp_l[15:8];
    wire [7:0] abs_r=samp_r[15] ? -samp_r[15:8] : samp_r[15:8];
    wire [7:0] raw_peak=abs_l>abs_r ? abs_l : abs_r;
    wire [7:0] capped_peak=raw_peak[7] ? 8'd127 : raw_peak;
    wire [7:0] peak_now=capped_peak>rain_peak ? capped_peak : rain_peak;
    reg        ph;                 // 点内相位: 1=本样本提交点(用上一拍样本)
    reg signed [7:0] acc;          // 上一拍样本(提交时与当前求平均)
    reg [8:0]  pc;                 // 页内点指针 0..399(自由跑取模)
    reg [8:0]  cnt_a, cnt_b;       // 每页覆盖计数: 自上次换入后写入的点数
    reg        disp;               // 当前显示页(0/1)
    reg        done_a, done_b;     // 页完成旗 = 覆盖计数到 400(与 pc 起点无关)
    reg        page_valid;         // 至少完成过一次换页(此前不画, 免未写内容)
    reg        vs_d;
    reg        saw_nz;             // 本帧出现过非零样本
    reg [4:0]  mute_cnt;           // 连续静音帧数

    wire       vs_rise = vs_in & ~vs_d;
    wire signed [8:0]  psum = acc + q8;
    wire signed [7:0]  pt   = psum[8:1];
    wire commit_point=ph;
    wire signed [7:0] stored_point=pt;

    // 帧级静音 -> 衰减移位(读侧组合右移, 不写 RAM): 3 帧起每帧 +1, 到 8 隐藏
    wire [5:0] sh_raw = {2'b00, mute_cnt} - 6'd2;
    wire [3:0] shift  = (mute_cnt < 5'd3) ? 4'd0
                      : ((sh_raw > 6'd8)  ? 4'd8 : sh_raw[3:0]);
    wire       hidden = (shift == 4'd8);
    wire       swap_do = vs_rise & ~hidden &
                         (disp ? done_a : done_b);   // done[~disp]
    // 写页选择: 正常=非显示页; 换页沿当拍=改投新写页(=换页前的显示页)。
    // 若在换页沿直接抑制写, 会在"正写的页"留一个 1 格洞, 该页换入显示时
    // 会短暂画出一个错点(板上=未写 BRAM 读 0 的中线点, 数秒才被后续
    // pass 覆盖); 重定向则点数不缺、两页随时完整。
    wire       wr_page = swap_do ? disp : ~disp;
    wire [9:0] wa      = {wr_page, pc};

    (* ram_style = "bram" *) reg signed [7:0] pmem [0:1023];
    // 写口: 与指针推进同一条件(统一采样合同), 永不写换页沿之后的显示页
    always @(posedge clk_pixel)
        if (samp_strobe && commit_point && !rain_mode) pmem[wa] <= stored_point;

    always @(posedge clk_pixel or negedge rst_n) begin
        if (!rst_n) begin
            theme_d<=0;
            ph <= 1'b0; acc <= 8'sd0; pc <= 9'd0; disp <= 1'b0;
            cnt_a <= 9'd0; cnt_b <= 9'd0;
            done_a <= 1'b0; done_b <= 1'b0; page_valid <= 1'b0;
            vs_d <= 1'b0; saw_nz <= 1'b0; mute_cnt <= 5'd0;
        end else begin
            vs_d <= vs_in;theme_d<=theme_sel;
            // 帧边界: 换已完成页 + 静音计数
            if (vs_rise) begin
                if (saw_nz)               mute_cnt <= 5'd0;
                else if (mute_cnt < MUTE_SAT) mute_cnt <= mute_cnt + 5'd1;
                saw_nz <= 1'b0;
                if (swap_do) begin
                    disp       <= ~disp;
                    // 只清被换入页的完成旗+覆盖计数; 写侧自由跑不重启 pc:
                    // 页周期 16.67ms 略长于帧 16.58ms, 若每次换页重启写序,
                    // 完成时刻恒错过下一个 vsync(差 0.09ms)⇒退化成隔帧才换页。
                    // 完成判定用覆盖计数(写满 400 点), 与 pc 起点无关 --
                    // pc==399 判定会让首圈从页尾起步的页带着未写格被换入
                    // (仿真 X/板上中线点, 需数秒才被漂移窗口覆盖自愈)。
                    if (disp) begin done_a <= 1'b0; cnt_a <= 9'd0; end
                    else      begin done_b <= 1'b0; cnt_b <= 9'd0; end
                    page_valid <= 1'b1;
                end
            end
            // 采样(统一合同, 不再让位换页沿): 写/指针/计数/相位/acc 同拍原子。
            // 换页沿撞采样时 wa 已改投新写页, 指针与计数随写推进, 序列不断。
            if (samp_strobe && !rain_mode) begin
                acc <= q8;
                if (q8_nz && hidden) begin
                    // 重入: 陈旧内容立即停画(page_valid 清零)并从 0 重捕获 --
                    // 否则帧边界 mute_cnt 清零会让衰减瞬间回 0, 旧页满幅闪回
                    // 1~2 帧; page_valid 在下一次换页时重新置位。
                    pc <= 9'd0; ph <= 1'b0; page_valid <= 1'b0;
                    done_a <= 1'b0; done_b <= 1'b0;
                    cnt_a <= 9'd0; cnt_b <= 9'd0;
                end else begin
                    ph <= ~ph;
                    if (commit_point) begin
                        pc <= (pc == P_LAST) ? 9'd0 : (pc + 9'd1);
                        // 覆盖计数: 本页写满 400 点(第 400 点落位)才算完成
                        if (wr_page) begin
                            if (cnt_b == P_LAST) done_b <= 1'b1;
                            else                 cnt_b <= cnt_b + 9'd1;
                        end else begin
                            if (cnt_a == P_LAST) done_a <= 1'b1;
                            else                 cnt_a <= cnt_a + 9'd1;
                        end
                    end
                end
                if (q8_nz) saw_nz <= 1'b1;
            end
            // Production style changes include morning<->night, even though
            // both use the line renderer. Never repaint a previous theme's
            // valid page under the new color; recapture a full page first.
            if(theme_changed || (rain_mode && !rain_active)) begin
              ph<=0;pc<=0;cnt_a<=0;cnt_b<=0;done_a<=0;done_b<=0;page_valid<=0;
              mute_cnt<=0;saw_nz<=0;
            end
        end
    end


    localparam [9:0] POEM_END_FRAME=10'd954;
    localparam [9:0] LOOP_LAST_FRAME=(PCM_FRAMES-1)/1600;
    localparam [10:0] LOOP_LAST_PHASE=(PCM_FRAMES-1)%1600;
    reg [10:0] pcm_phase;
    reg [9:0] poem_frame;
    wire loop_wrap=RAIN_LOOP && rain_active && poem_sample_valid &&
                   poem_frame==LOOP_LAST_FRAME && pcm_phase==LOOP_LAST_PHASE;
    always @(posedge clk_pixel or negedge rst_n)
      if(!rst_n) begin pcm_phase<=0;poem_frame<=0;end
      else if(!RAIN_STYLE || !rain_active) begin pcm_phase<=0;poem_frame<=0;end
      else if(loop_wrap) begin pcm_phase<=0;poem_frame<=0;end
      else if(poem_sample_valid) begin
        // This is a display scheduler, not the audio player. Once the final
        // cue ends, no later time value is used; freeze here and let WAV finish.
        if(!RAIN_LOOP && poem_frame==POEM_END_FRAME) begin pcm_phase<=0;end
        else if(pcm_phase==11'd1599) begin pcm_phase<=0;poem_frame<=poem_frame+1'b1;end
        else pcm_phase<=pcm_phase+1'b1;
      end
    reg [2:0] clock_line,clock_tail;
    reg [4:0] clock_age;
    reg clock_visible;
    reg event_start_hit,event_end_hit,event_fade_hit;
    // POETRY_EVENT_TABLE_BEGIN
    localparam [9:0] CUE_START0=10'd29, CUE_END0=10'd123;
    localparam [9:0] CUE_START1=10'd153, CUE_END1=10'd245;
    localparam [9:0] CUE_START2=10'd273, CUE_END2=10'd369;
    localparam [9:0] CUE_START3=10'd401, CUE_END3=10'd498;
    localparam [9:0] CUE_START4=10'd527, CUE_END4=10'd617;
    localparam [9:0] CUE_START5=10'd647, CUE_END5=10'd749;
    localparam [9:0] CUE_START6=10'd773, CUE_END6=10'd852;
    localparam [9:0] CUE_START7=10'd873, CUE_END7=10'd953;
    always @* begin case(clock_line)
      3'd0:begin event_start_hit=(poem_frame==CUE_START0);event_end_hit=(poem_frame==CUE_END0);event_fade_hit=(poem_frame==(CUE_END0-10'd6));end
      3'd1:begin event_start_hit=(poem_frame==CUE_START1);event_end_hit=(poem_frame==CUE_END1);event_fade_hit=(poem_frame==(CUE_END1-10'd6));end
      3'd2:begin event_start_hit=(poem_frame==CUE_START2);event_end_hit=(poem_frame==CUE_END2);event_fade_hit=(poem_frame==(CUE_END2-10'd6));end
      3'd3:begin event_start_hit=(poem_frame==CUE_START3);event_end_hit=(poem_frame==CUE_END3);event_fade_hit=(poem_frame==(CUE_END3-10'd6));end
      3'd4:begin event_start_hit=(poem_frame==CUE_START4);event_end_hit=(poem_frame==CUE_END4);event_fade_hit=(poem_frame==(CUE_END4-10'd6));end
      3'd5:begin event_start_hit=(poem_frame==CUE_START5);event_end_hit=(poem_frame==CUE_END5);event_fade_hit=(poem_frame==(CUE_END5-10'd6));end
      3'd6:begin event_start_hit=(poem_frame==CUE_START6);event_end_hit=(poem_frame==CUE_END6);event_fade_hit=(poem_frame==(CUE_END6-10'd6));end
      3'd7:begin event_start_hit=(poem_frame==CUE_START7);event_end_hit=(poem_frame==CUE_END7);event_fade_hit=(poem_frame==(CUE_END7-10'd6));end
      default:begin event_start_hit=(poem_frame==10'd1023);event_end_hit=(poem_frame==10'd1023);event_fade_hit=(poem_frame==10'd1017);end
    endcase end
    // POETRY_EVENT_TABLE_END
    always @(posedge clk_pixel or negedge rst_n)
      if(!rst_n) begin clock_line<=0;clock_age<=0;clock_tail<=0;clock_visible<=0;end
      else if(!rain_active || loop_wrap) begin clock_line<=0;clock_age<=0;clock_tail<=0;clock_visible<=0;end
      else if(poem_sample_valid && pcm_phase==1599) begin
        if(clock_visible && clock_age!=31) clock_age<=clock_age+1'b1;
        if(clock_tail!=0) clock_tail<=clock_tail-1'b1;
        if(event_start_hit) begin clock_visible<=1;clock_age<=0;clock_tail<=0;end
        if(event_fade_hit) clock_tail<=3'd6;
        if(event_end_hit) begin
          clock_visible<=0;clock_age<=0;clock_tail<=0;
          if(clock_line!=3'd7)clock_line<=clock_line+1'b1;
        end
      end
    reg [9:0] shown_frame;
    reg shown_poetry,cue_visible;
    reg [2:0] cue_line,shown_tail;
    reg [4:0] shown_age;
    reg [3:0] band_fade;
    wire poem_request=poetry_en && rain_active && poem_frame<POEM_END_FRAME;
    always @(posedge clk_pixel or negedge rst_n)
      if(!rst_n) begin shown_frame<=0;shown_poetry<=0;band_fade<=0;cue_visible<=0;cue_line<=0;shown_age<=0;shown_tail<=0;end
      else if(vs_rise) begin
        shown_frame<=poem_frame;shown_poetry<=poem_request;
        cue_line<=clock_line;cue_visible<=clock_visible;shown_age<=clock_age;shown_tail<=clock_tail;
        if(!rain_active) band_fade<=0;
        else if(poem_request && band_fade<8) band_fade<=band_fade+1'b1;
        else if(!poem_request && band_fade!=0) band_fade<=band_fade-1'b1;
      end
    wire [9:0] age={5'd0,shown_age};
    wire [9:0] remaining=shown_tail==0 ? 10'd100 : {7'd0,shown_tail};
    wire [10:0] text_x = hpos_in-11'd176;
    wire [2:0] text_slot = hpos_in[8:6]-3'd3;
    wire [5:0] glyph_x=hpos_in[5:0];
    // Three discrete alpha steps at either end; no full-screen blur or DSP blend.
    reg [2:0] char_delay;
    always @* case(text_slot)
      0:char_delay=2;1:char_delay=0;2:char_delay=5;3:char_delay=1;
      4:char_delay=6;5:char_delay=3;default:char_delay=4;
    endcase
    // Only the first 18 cue ticks affect entrance. Saturate before subtraction
    // so the per-character pixel path never needs a ten-bit variable subtractor.
    wire [4:0] entrance_age=shown_age;
    wire char_started=entrance_age>={2'd0,char_delay};
    wire [5:0] char_age={1'b0,entrance_age}-{3'd0,char_delay};
    wire [1:0] text_alpha = char_age<6'd6 || remaining<=3 ? 2'd1 :
                           (char_age<6'd12 || remaining<=6 ? 2'd2 : 2'd3);
    wire [3:0] char_rise = char_age<6'd8 ? 4'd8-char_age[3:0] : 4'd0;
    wire [10:0] glyph_top=11'd480+{7'd0,char_rise};
    wire [5:0] glyph_y=vpos_in[5:0]-6'd32-{2'd0,char_rise};
    wire text_zone = hpos_in>=11'd176 && hpos_in<11'd624 && !hpos_in[5] &&
                     vpos_in>=11'd480 && vpos_in<11'd520 && glyph_y<6'd32;
    wire [10:0] poetry_addr={cue_line,text_slot,glyph_y[4:0]};
    wire [63:0] poetry_rom_p;
    if(RAIN_STYLE) begin : g_poem_font
      rain_poetry_font #(.COLOR_FONT(COLOR_FONT)) u_poetry_font(
          .clk(clk_pixel),.addr(poetry_addr),.glyph(poetry_rom_p),
          .color_read(color_font_read),.color_addr(color_font_addr),.color_row(color_font_row));
    end else begin : g_no_poem_font
      assign poetry_rom_p=64'd0;
      assign color_font_row=16'd0;
    end
    reg poem_mask_p;
    reg [4:0] poem_px_p;
    reg [23:0] rain_bg_p;
    reg [1:0] poem_alpha_p;
    // Constant alpha blends are computed BEFORE the final output stage.
    function [7:0] text_blend;
      input [7:0] bg; input [7:0] fg; input [1:0] alpha;
      begin case(alpha)
        1:text_blend=(bg>>1)+(bg>>2)+(fg>>2);
        2:text_blend=(bg>>1)+(fg>>1);
        default:text_blend=fg;
      endcase end
    endfunction
    // Ordered pixel dither interpolates the power-of-two darkening steps
    // across sixteen scanlines. At the start of the band coverage is zero.
    wire [3:0] shade_threshold={hpos_in[0],vpos_in[0],hpos_in[1],vpos_in[1]};
    wire [6:0] shade_y=vpos_in[6:0]-7'd76; // y=460 modulo 128
    wire [2:0] shade_base=shade_y[6:4];
    wire [2:0] shade_step=shade_base+{2'd0,(shade_y[3:0]>shade_threshold)};
    wire rain_band_in=rain_mode && rain_active && de_in && vpos_in>=460 && vpos_in<570;
    function [7:0] rain_glass;
      input [7:0] c,tint;
      input [2:0] level;
      reg [7:0] offset;
      begin
        case(level)
          1:offset=tint>>3;
          2:offset=tint>>2;
          3:offset=(tint>>2)+(tint>>3);
          default:offset=tint>>1;
        endcase
        rain_glass=level==0 ? c : (c>>1)+offset+
          ((level==1 || level==2) ? c>>2 : 8'd0)+
          ((level==1 || level==3) ? c>>3 : 8'd0);
      end
    endfunction
    wire [2:0] rain_shade=band_fade!=0 ? shade_step :
      (vpos_in<536 ? 3'd0 : vpos_in<552 ? 3'd1 : 3'd2);
    wire [23:0] rain_back_n=rain_band_in ? {
      rain_glass(rgb_in[23:16],8'd20,rain_shade),
      rain_glass(rgb_in[15:8],8'd43,rain_shade),
      rain_glass(rgb_in[7:0],8'd33,rain_shade)} : rgb_in;
    always @(posedge clk_pixel or negedge rst_n)
      if(!rst_n) begin poem_mask_p<=0;poem_px_p<=0;rain_bg_p<=0;poem_alpha_p<=0;end
      else begin
        poem_mask_p<=RAIN_STYLE && rain_mode && en && shown_poetry && cue_visible && char_started && text_zone && de_in;
        poem_px_p<=glyph_x[4:0];
        rain_bg_p<=rain_back_n;
        poem_alpha_p<=text_alpha;
      end
    // ---------------- 读侧: BRAM 1 拍 + 输出寄存 1 拍(统一 2 拍) ----------
    // 2px/点: 像素 x 用 entry[(x-1)>>1]; x=0 不画(下一点越界), 台阶在屏上
    // 整体右移 1px, 观感等价。读地址取当前 hpos_in, ram_q 次拍与 _p 流对齐。
    wire [8:0] p_rd = (hpos_in[9:1] > 9'd399) ? 9'd399 : hpos_in[9:1];
    wire [9:0] ra  = {disp, p_rd};

    // 89-A1 P1: 条带窗口读使能(输入拍)。与输出拍 on_band 同源 -- on_band 用
    // _p(t1)=本拍的 _in, 故此处在 _in 上取同一判定; en/page_valid/hidden 只在
    // vsync 或 hidden 期变化, 而那两种时刻条带内 draw 恒 0, 位等价不受影响。
    // on_row 依赖读出数据(y_now), 不进使能: 读窗=整条带, 行选择仍在输出拍。
    // 119: shared band predicates (identical operands/widths, no semantic change)
    wire in_x_1_799_in  = (hpos_in >= 11'd1)   && (hpos_in <= 11'd799);
    wire in_y_band_in   = (vpos_in >= BAND_V0) && (vpos_in <= BAND_V1);
    wire rd_en = en & page_valid & ~hidden & de_in
               & in_x_1_799_in & !rain_mode & in_y_band_in;

    reg signed [7:0] ram_q;

    // Isolated classical-style resource candidate. No production promotion.
    (* ram_style = "bram" *) reg [15:0] classical_mem [0:63];
    reg [15:0] classical_q;
    reg classical_valid, update_busy,update_pending;
    reg [5:0] update_idx;
    reg [1:0] update_phase;
    reg [3:0] cadence;
    wire [5:0] classical_pixel_idx=hpos_in[9:4]-6'd1;
    wire [5:0] classical_ra = update_busy ? update_idx : classical_pixel_idx;
    reg [6:0] captured_amplitude;
    wire [5:0] old_height = classical_valid ? classical_q[15:10] : 6'd0;
    wire [5:0] old_peak = classical_valid ? classical_q[9:4] : 6'd0;
    wire [3:0] old_age = classical_valid ? classical_q[3:0] : 4'd0;
    wire [6:0] amplitude = captured_amplitude;
    wire [6:0] scaled_target = {2'd0,amplitude[6:2]} + {4'd0,amplitude[6:4]};
    wire [5:0] target_height = scaled_target>7'd38 ? 6'd38 : scaled_target[5:0];
    wire [1:0] release_step = (cadence==0 || cadence==3 || cadence==6 || cadence==9 || cadence==12) ? 2'd2 : 2'd1;
    wire peak_step = !(cadence==0 || cadence==5 || cadence==10);
    wire signed [6:0] height_delta=$signed({1'b0,target_height})-$signed({1'b0,old_height});
    wire signed [6:0] release_bound=-$signed({5'd0,release_step});
    wire [5:0] next_height=height_delta>7'sd10 ? old_height+6'd10 :
         height_delta<release_bound ? old_height-release_step : target_height;
    wire [5:0] falling_peak = old_peak>6'd0 && peak_step ? old_peak-1'b1 : old_peak;
    wire [5:0] next_peak = next_height>=old_peak ? next_height :
         (old_age<4'd10 ? old_peak : (falling_peak>next_height ? falling_peak : next_height));
    wire [3:0] next_age = next_height>=old_peak ? 4'd0 : old_age<4'd10 ? old_age+1'b1 : old_age;
    wire state_write = update_busy && update_phase==2'd1 && !theme_changed && rain_active && rain_mode;
    always @(posedge clk_pixel) begin
        classical_q <= classical_mem[classical_ra];
        if(state_write) classical_mem[update_idx] <= {next_height,next_peak,next_age};
    end
    // Apply envelope once per 16-sample group, 48 groups per sweep (16ms at48kHz).
    // Existing waveform buffer remains exclusively for morning/night.
    always @(posedge clk_pixel or negedge rst_n) begin
        if(!rst_n) begin
            classical_valid<=0;update_busy<=0;update_idx<=0;update_phase<=0;cadence<=0;
            captured_amplitude<=0;rain_div<=0;rain_peak<=0;update_pending<=0;
        end else if(theme_changed || !rain_mode || !rain_active) begin
            classical_valid<=0;update_busy<=0;update_idx<=0;update_phase<=0;cadence<=0;
            captured_amplitude<=0;rain_div<=0;rain_peak<=0;update_pending<=0;
        end else begin
            if(samp_strobe) begin
                rain_div<=rain_div==15 ? 4'd0 : rain_div+1'b1;
                rain_peak<=rain_div==15 ? 8'd0 : peak_now;
                if(rain_div==15) begin
                    captured_amplitude<=peak_now[6:0];update_pending<=1;
                end
            end
            if(update_pending && !update_busy &&
               (!de_in || vpos_in<11'd522 || vpos_in>11'd569 ||
                (hpos_in[3:0]>=4'd9 && hpos_in[3:0]<=4'd12))) begin
                update_busy<=1;update_phase<=0;update_pending<=0;
            end
            if(update_busy) begin
                if(update_phase==2) begin
                    update_phase<=0;update_busy<=0;
                    if(update_idx==47) begin
                        update_idx<=0;classical_valid<=1;
                        cadence<=cadence==14 ? 4'd0 : cadence+1'b1;
                    end else update_idx<=update_idx+1'b1;
                end else update_phase<=update_phase+1'b1;
            end
        end
    end

    // 一级打拍的流信号(与 ram_q 同拍, 供组合计算与输出寄存)
    reg [23:0] rgb_p;
    reg [10:0] hpos_p, vpos_p;
    reg        de_p, hs_p, vs_p;

    always @(posedge clk_pixel or negedge rst_n) begin
        if (!rst_n) begin
            ram_q  <= 8'sd0;
            rgb_p  <= 24'd0; hpos_p <= 11'd0; vpos_p <= 11'd0;
            de_p   <= 1'b0;  hs_p   <= 1'b0;   vs_p   <= 1'b0;
        end else begin
            if (rd_en) ram_q <= pmem[ra];   // 89-A1 P1: 条带窗口外不读 BRAM
            rgb_p  <= rgb_in;  hpos_p <= hpos_in; vpos_p <= vpos_in;
            de_p   <= de_in;   hs_p   <= hs_in;    vs_p   <= vs_in;
        end
    end

    wire signed [7:0] v_eff = ram_q >>> shift;   // 衰减=读侧组合右移(不写 RAM)
    wire signed [4:0] o_eff = v_eff[7:3];        // >>3: -16..15
    // 饱和到 ±13(条带 28px 内含 2px 线宽), 负字面量一元负号在前(TD 坑)
    wire signed [4:0] s_eff = (o_eff > 5'sd13)  ? 5'sd13
                            : ((o_eff < -5'sd13) ? -5'sd13 : o_eff);
    wire signed [11:0] y_s = W_MID - s_eff;      // 波形向上 = 亮
    wire [10:0] y_now = y_s[10:0];

    // ---------------- 覆盖: 主题色 12bit 小 LUT ----------------
    reg [11:0] wcol12;
    always @* case (theme_sel)
        2'd0:    wcol12 = 12'hFC8;   // 晨光暖金 #FFCC88(a1_02 修正: 首版 C06 系玫红)
        2'd1:    wcol12 = 12'h7DC;   // 雨景浅青
        default: wcol12 = 12'h89F;   // 夜景蓝紫(2/3)
    endcase
    wire [23:0] wcol = {wcol12[11:8], wcol12[11:8], wcol12[7:4], wcol12[7:4],
                        wcol12[3:0], wcol12[3:0]};

    wire in_x_1_799_p   = (hpos_p >= 11'd1)   && (hpos_p <= 11'd799);
    wire in_y_band_p    = (vpos_p >= BAND_V0) && (vpos_p <= BAND_V1);
    wire on_band = de_p && in_x_1_799_p && in_y_band_p;
    // Only consumed under on_band (520..548): target rows 521..548.
    // The interval is shorter than32, so equality modulo32 is unique here.
    wire [4:0] row_sum = vpos_p[4:0] + s_eff[4:0];
    wire on_row = (row_sum == 5'd22) || (row_sum == 5'd23);  // 2px 线宽
    wire [7:0] abs_amp = v_eff[7] ? -v_eff : v_eff;
    wire [5:0] shown_height=classical_q[15:10];
    wire [5:0] shown_peak=classical_q[9:4];
    wire [5:0] height_depth=6'd58-vpos_p[5:0];
    wire [6:0] peak_depth={1'b0,shown_peak}+7'd2;
    wire in_x_16_783_p = (hpos_p >= 11'd16) && (hpos_p < 11'd784);
    wire in_y_516_564_p = (vpos_p >= 11'd522) && (vpos_p <= 11'd569);
    wire classical_window = de_p && in_x_16_783_p && in_y_516_564_p;
    // rain_bar moved below the shared row/depth group
    // 119: shared sub-expressions hoisted above first use (same operands/widths)
    wire [6:0] depth7        = {1'b0,height_depth};
    wire [6:0] peak_depth_m1 = peak_depth - 7'd1;
    wire depth_at_peak       = (depth7 == peak_depth);
    wire depth_at_peak_m1    = (depth7 == peak_depth_m1);
    wire row_2_8             = (hpos_p[3:0] >= 4'd2) && (hpos_p[3:0] <= 4'd8);
    wire row_3_7             = (hpos_p[3:0] >= 4'd3) && (hpos_p[3:0] <= 4'd7);
    wire gold_peak = classical_window && (shown_peak >= 6'd3) &&
         ((row_2_8 && depth_at_peak) || (row_3_7 && depth_at_peak_m1));
    wire rain_bar = classical_window && (shown_height != 6'd0) && row_3_7 &&
         (height_depth <= shown_height) && (height_depth != 6'd0);
    wire ground_line=1'b0; //125: bars meet footer directly, no separate baseline.
    wire classical_enable=en && classical_valid && !theme_changed && rain_active;
    wire draw = rain_mode ? (classical_enable && rain_bar) :
         (en && page_valid && !hidden && !theme_changed && on_band && on_row);
    wire [7:0] triple_depth={2'd0,height_depth}+{1'd0,height_depth,1'b0};
    wire [6:0] twice_height={shown_height,1'b0};
    // Select compact ink code first; one shared constant palette decoder.
    wire [2:0] jade_ink=hpos_p[3:0]==4'd5 ? 3'd3 :
         triple_depth>=twice_height ? 3'd2 : triple_depth>=shown_height ? 3'd1 : 3'd0;
    wire ink_peak=classical_enable && gold_peak;
    wire ink_body=draw;
    wire [2:0] ink_code=ink_peak ? ({1'b0,height_depth}==peak_depth ? 3'd4 : 3'd5) : jade_ink;
    reg [23:0] ink_rgb;
    always @* case(ink_code)
      0:ink_rgb=24'h608c7f;
      1:ink_rgb=24'h7fa490;
      2:ink_rgb=24'ha7ba97;
      3:ink_rgb=24'h97b197;
      4:ink_rgb=24'he0cc9a;
      default:ink_rgb=24'hbca674;
    endcase
    wire [23:0] baseline_color={
         (rain_bg_p[23:16]-(rain_bg_p[23:16]>>2)+8'd47),
         (rain_bg_p[15:8]-(rain_bg_p[15:8]>>2)+8'd41),
         (rain_bg_p[7:0]-(rain_bg_p[7:0]>>2)+8'd28)};
    wire [5:0] cov_index={5'd31-poem_px_p,1'b0};
    wire [1:0] coverage=poetry_rom_p[cov_index +: 2];
    wire glyph_on=poem_mask_p && coverage!=0;
    // The font coverage arrives with the background; select ink before blending.
    wire solid_coverage=coverage>=2;
    wire [23:0] glyph_ink=solid_coverage ? 24'he6d09c : 24'hb9a574;
    wire [1:0] glyph_alpha=solid_coverage ? poem_alpha_p : 2'd1;
    wire [23:0] glyph_color={text_blend(rain_bg_p[23:16],glyph_ink[23:16],glyph_alpha),
                            text_blend(rain_bg_p[15:8],glyph_ink[15:8],glyph_alpha),
                            text_blend(rain_bg_p[7:0],glyph_ink[7:0],glyph_alpha)};
    wire [23:0] final_rgb = rain_mode ? (glyph_on ? glyph_color :
         ((ink_peak || ink_body) ? ink_rgb :
          classical_enable && ground_line ? baseline_color : rain_bg_p)) :
         (draw ? wcol : rgb_p);

    always @(posedge clk_pixel or negedge rst_n) begin
        if (!rst_n) begin
            rgb_out  <= 24'd0; hs_out <= 1'b0; vs_out <= 1'b0;
            de_out   <= 1'b0; hpos_out <= 11'd0; vpos_out <= 11'd0;
        end else begin
            rgb_out  <= final_rgb;
            hs_out   <= hs_p;   vs_out  <= vs_p;
            de_out   <= de_p;   hpos_out <= hpos_p; vpos_out <= vpos_p;
        end
    end
end
endgenerate

endmodule

 
// Three remaining DSPs implement the RGB gains without a LUT multiplier.
module color_gain(input wire clk,input wire [14:0] levels,
                  input wire [23:0] rgb_in,output wire [23:0] rgb_out);
    // UI steps are 0..20 (0..100 display points). Gain is 50..100%.
    function [8:0] coefficient;
        input [4:0] step;
        begin
            case(step)
                5'd0:coefficient=9'd128;
                5'd1:coefficient=9'd134;
                5'd2:coefficient=9'd141;
                5'd3:coefficient=9'd147;
                5'd4:coefficient=9'd154;
                5'd5:coefficient=9'd160;
                5'd6:coefficient=9'd166;
                5'd7:coefficient=9'd173;
                5'd8:coefficient=9'd179;
                5'd9:coefficient=9'd186;
                5'd10:coefficient=9'd192;
                5'd11:coefficient=9'd198;
                5'd12:coefficient=9'd205;
                5'd13:coefficient=9'd211;
                5'd14:coefficient=9'd218;
                5'd15:coefficient=9'd224;
                5'd16:coefficient=9'd230;
                5'd17:coefficient=9'd237;
                5'd18:coefficient=9'd243;
                5'd19:coefficient=9'd250;
                default:coefficient=9'd256;
            endcase
        end
    endfunction
    genvar channel;
    generate for(channel=0;channel<3;channel=channel+1) begin:g_color
        wire [8:0] gain=coefficient(levels[5*channel+:5]);
        wire [35:0] product;
        EG_PHY_MULT18 #(.INPUTREGA("DISABLE"),.INPUTREGB("DISABLE"),
            .OUTPUTREG("DISABLE"),.MODE("MULT18X18C")) multiply(
            .a({10'd0,rgb_in[8*channel+:8]}),.b({9'd0,gain}),.p(product),
            .signeda(1'b0),.signedb(1'b0),.acin(18'd0),.bcin(18'd0),
            .sourcea(1'b1),.sourceb(1'b1),.cea(1'b1),.ceb(1'b1),.cepd(1'b1),
            .rstan(1'b1),.rstbn(1'b1),.rstpdn(1'b1),.clk(clk),.acout(),.bcout());
        assign rgb_out[8*channel+:8]=product[15:8];
    end endgenerate
endmodule
