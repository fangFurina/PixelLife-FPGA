`timescale 1ns/1ps
/*********************************************************************
 * error_collect.v -- 35 工程 D03 S1[恢复层收敛第一步: 只读采集 + 事件行]
 *
 * 职责: 把工程里分散的看门狗/错误状态收敛成"统一错误码 + 上电以来计数",
 *       经 uart_status_reporter 的事件行上报。**不接管任何行为** —— 全部
 *       input 只读旁路, 现有数据/控制通路一行未改(与 D02 S1 同款契约)。
 *
 * 采集源(全部为已有状态口, 见 top.v 现成线网):
 *   sd_state_code[3:0]    bmp_read 状态码 (0=SD重初始化 1=IDLE 2=读 3=请求写 4=写文件 a/b=错误)
 *   sd_dbg_state[4:0]     bmp_read 内部 5bit 状态 (0x1F=ST_ERROR, 4s 看门狗兜底)
 *   sd_dbg_skip[3:0]      bmp_read 本轮连续跳图计数
 *   sd_wav_scan_done      wav_scan 头扫描完成
 *   sd_tr_dbg[2:0]        transition_ctrl 状态机 (0 IDLE ... 6 GRID)
 *
 * 错误码表(2 位十六进制, 与方案卡 4.1 一致):
 *   00 SELF      开机自检行(非错误; 证明"采集->事件行"全链在线且当前无错误)
 *   01 BMP_WD    sd_dbg_state 进入 0x1F            -> bmp_read 4s 看门狗兜底进错误态
 *   02 BMP_SKIP  sd_dbg_skip 变为非 0/继续增大     -> 坏图被跳过
 *   0A BMP_ERRA  state_code 进入 0xa               -> 分区/BPB 解析失败
 *   0B BMP_ERRB  state_code 进入 0xb               -> 目录中无合法 BMP
 *   10 SD_REINIT state_code 由非 0 回落 0          -> SD 驱动重初始化
 *   20 TR_STUCK  tr_dbg 连续非 0 超过阈值          -> 转场没走完(阈值见 TR_STUCK_CLKS)
 *   30 WAV_ABORT wav_scan_done 由 1 回落 0         -> 扫描完成后被中止/重扫
 *   51 CFG_PRD   period_cfg.oor 上升沿(41-S3)      -> 轮播周期请求越界被钳位
 *                  (cfg_oor 为 clk 域准静态电平, 本模块内 2FF 进 sd 域后取沿)
 *   04 BMP_TRUNC bmp_trunc 脉冲(48-S2)             -> 文件读完而像素不足(哨兵,
 *                  现行两档位下算术上恒假 => 板级预期恒 0)
 *   11 BMP_ERR_HDR bmp_error 置为 ERR_HEADER(48-S1)-> BMP 头校验失败(进恢复环)
 *                  (bmp_error 进 IDLE 自清=只可见 1 拍, 与上一拍比较取沿;
 *                   2=TRUNCATED/3=TIMEOUT 不占独立槽, 其跳过经 02 BMP_SKIP 体现)
 *
 * 时钟域:
 *   - 采集与计数: sd_card_clk 域(与 bmp_read/wav_scan 同域) -> 边沿检测天然
 *     安全, 不跨域采集, 不会漏掉单拍事件(state_code 的 a/b 只持续 1 个 sd
 *     时钟; 200ms 采样式观测会漏, 本模块不会)。
 *   - 上报: clk(50M 晶振)域。跨域只走"源域锁存 + toggle 2FF + 回 ack"四相
 *     握手(与 D02 同款机制, 不新增 CDC 方案); 数据在 toggle 前锁存、ack 前
 *     保持 -> 目的域采样点永远落在数据稳定窗口内。
 *   - tr_dbg 为转场 FSM 状态码(帧边界更新, 60Hz 量级), 逐位 2FF 采样后做
 *     "连续非 0 计数"; 单拍采样毛刺最多让计数器 +1, 下一拍采到 0 立即清零,
 *     不会造成误报(阈值 10s 量级, 远高于最慢合法加载 + 转场时长)。
 *
 * 复位: rst_n(异步, 与全工程一致)。
 * 门控: EV_EN=0 时 ev_req 恒 0(事件通道整体关闭, 含自检行), 状态行不受影响;
 *       关断同时立即回 ack, 采集侧不会卡在握手态。
 * 编写: 2026-09-10 (D03 S1, 对象工程 35 = 34 逐字节副本)
 * 48-S2: 事件槽 9 -> 11(0x04 BMP_TRUNC / 0x11 BMP_ERR_HDR, 与 S1 恢复环的
 *        bmp_error/bmp_trunc 对接), 新增 sd_bmp_trunc/sd_bmp_error 两输入。
 * 60-IR-S1(2026-09-20): 加第 12 槽 = IR 载荷槽(标定通道)。ev_code 直接放
 *        红外命令码(8bit 载荷, 17 键互异可辨; 键值 0x02/0x10/0x30 与既有错误码
 *        撞名 => 加 ev_src 源标志, 上报器据此打 SRC=IR 区分)。输入 ir_key_ev/
 *        ir_key_cmd 为 clk 域(ir_nec_dec 输出, 8 拍脉冲+保持型数据), 本模块
 *        2FF 进 sd 域取沿(同频异源 8 拍惯例, cfg_oor 先例的结构扩展)。
 *********************************************************************/
module error_collect #(
    parameter integer SELF_CLKS     = 7_500_000,     // 150ms @50MHz: 自检事件延迟
    parameter integer TR_STUCK_CLKS = 500_000_000,   // 10s @50MHz: 转场非 0 持续阈值
                                                     // (正常最坏: ARMED 等慢加载 6s +
                                                     //  GUARD/FOUT/FIN 约 0.7s -> 余量充足,
                                                     //  零误报优先于快报)
    parameter         EV_EN         = 1'b1,
    parameter         IR_RAW_DIAG   = 1'b1, // 78 production disables ambiguous raw CODE reports
    parameter integer DIAG_CLKS     = 50_000_000    // 60-i1-b2 诊断件: 边沿统计窗 1s @50MHz(sd 域)
)(
    input  wire        clk,             // 上报域 (50M 晶振)
    input  wire        rst_n,
    // ---- sd 采集域只读源 ----
    input  wire        sd_clk,          // sd_card_clk (50M PLL, 与 bmp_read 同域)
    input  wire [3:0]  sd_state_code,
    input  wire [4:0]  sd_dbg_state,
    input  wire [3:0]  sd_dbg_skip,
    input  wire        sd_wav_scan_done,
    input  wire [2:0]  sd_tr_dbg,
    input  wire        cfg_oor,         // 41-S3: period_cfg.oor(clk 域准静态电平)
    input  wire        sd_bmp_trunc,    // 48-S2: bmp_read 完成时像素不足(1 拍脉冲, sd 域)
    input  wire [2:0]  sd_bmp_error,    // 48-S1: bmp_read 错误码(0=无 1=头坏 2=短链 3=超时, 进 IDLE 自清)
    // ---- 60-IR-S1: 红外标定通道(clk 域, ir_nec_dec 输出; 8 拍脉冲+保持型命令码) ----
    input  wire        ir_key_ev,
    input  wire [7:0]  ir_key_cmd,
    input  wire        ir_lvl,          // 60-i1-b2: 原始电平(clk 域 2FF 后), 数下降沿=P4 有无活动
    // ---- 事件输出(clk 域, 电平保持到 ev_ack) ----
    output wire        ev_req,
    output reg  [7:0]  ev_code,
    output reg  [11:0] ev_cnt,          // 3 位十进制 BCD (0..999, 饱和不回绕)
    output reg         ev_src,          // 60-IR-S1: 0=错误槽 / 1=IR 载荷槽(与 ev_code 同拍稳定)
    input  wire        ev_ack           // 上报器发完事件行后的单拍应答
);

    // ================= 1) sd 域: tr_dbg 采样 + 连续非 0 计数 =================
    reg [2:0] tr_s1, tr_s2;

    // 41-S3: cfg_oor(clk 域准静态) -> sd 域 2FF
    reg oor_s1, oor_s2;
    always @(posedge sd_clk or negedge rst_n) begin
        if (!rst_n) begin oor_s1 <= 1'b0; oor_s2 <= 1'b0; end
        else begin oor_s1 <= cfg_oor; oor_s2 <= oor_s1; end
    end

    // 60-IR-S1: ir_key_ev(8 拍脉冲)/ir_key_cmd(保持型) clk 域 -> sd 域 2FF
    // (同频异源: 8 拍脉宽保证任意相位差不漏; cmd 在脉冲期间稳定)
    reg       ir_e_s1, ir_e_s2;
    reg [7:0] ir_c_s1, ir_c_s2;
    always @(posedge sd_clk or negedge rst_n) begin
        if (!rst_n) begin
            ir_e_s1 <= 1'b0; ir_e_s2 <= 1'b0; ir_c_s1 <= 8'd0; ir_c_s2 <= 8'd0;
        end else begin
            ir_e_s1 <= ir_key_ev;  ir_e_s2 <= ir_e_s1;
            ir_c_s1 <= ir_key_cmd; ir_c_s2 <= ir_c_s1;
        end
    end

    // 60-i1-b2 诊断件: 原始电平 clk->sd 2FF + 每秒统计下降沿数(饱和 0xFF)。
    // 到窗末若有活动(边沿>0) -> 经 IR 载荷槽发一行 CODE=<本窗边沿数> SRC=IR,
    // 用于把"P4 引脚有没有看到电平翻转"变成串口可数判据(接线/脚位 vs 解码问题一步分叉)。
    reg        ir_l_s1, ir_l_s2, ir_l_d;
    reg [7:0]  edge_w, edge_hold;
    reg [25:0] diag_cnt;
    reg        diag_fire;
    localparam [25:0] DIAG_MAX_C = DIAG_CLKS - 1;
    always @(posedge sd_clk or negedge rst_n) begin
        if (!rst_n) begin
            ir_l_s1 <= 1'b1; ir_l_s2 <= 1'b1; ir_l_d <= 1'b1;
            edge_w <= 8'd0; edge_hold <= 8'd0; diag_cnt <= 26'd0; diag_fire <= 1'b0;
        end else begin
            ir_l_s1 <= ir_lvl; ir_l_s2 <= ir_l_s1; ir_l_d <= ir_l_s2;
            diag_fire <= 1'b0;
            if (diag_cnt == DIAG_MAX_C) begin
                diag_cnt  <= 26'd0;
                diag_fire <= (edge_w != 8'd0);
                edge_hold <= edge_w;      // 冻结本窗计数(diag_fire 下一拍锁存时 edge_w 已清零)
                edge_w    <= 8'd0;
            end else begin
                diag_cnt <= diag_cnt + 26'd1;
            end
            if (ir_l_s2 && !ir_l_d && (edge_w != 8'hFF)) edge_w <= edge_w + 8'd1;
        end
    end

    // 60-i1-b3 时序抓取件: 静默>=150ms 后捕获首个突发的前 8 个低/高区间宽度
    // (100us/单位, 0xFF=饱和>=25.5ms), 捕完每 7ms 发一行 CODE=<宽度,十六进制>
    // SRC=IR、CNT 逐行 +1 => 终端自上而下 = 区间0..7(偶=低、奇=高, 从引导低起)。
    // 板上实测引导码/位宽后对齐解码窗(三分叉: 遥控时序偏差/环境红外噪声/接收头输出异常)。
    // 注: b2 的 1s 统计实际数的是**上升沿**(与下降沿等率, 语义不变); 本块起两沿分别命名。
    localparam integer CAP_ARM_CLKS = 7_500_000;    // 150ms @50MHz 静默门
    localparam integer DRN_GAP_CLKS = 550_000;      // 11ms @50MHz 捕获行发送间隔(须 > 事件发射全链往返 ~7.5ms, 7ms 时第 5 行被同槽合并吞掉, TB 实测)
    localparam [22:0] CAP_ARM_C = CAP_ARM_CLKS;
    localparam [19:0] DRN_GAP_C = DRN_GAP_CLKS;   // 550_000 > 2^19-1: 19 位会截断回绕(本项目 2^N 回绕老坑, 实测踩中)

    wire ir_rise = ir_l_s2 && !ir_l_d;   // 0->1
    wire ir_fall = !ir_l_s2 && ir_l_d;   // 1->0

    reg [1:0]  cap_st;        // 0=ARM 1=测低 2=测高 3=DRAIN
    reg [22:0] idle_cnt;
    reg [12:0] pre100;        // 100us 预分频(5000 clk)
    reg [7:0]  dur;
    reg [2:0]  cap_i, cap_rd;
    reg [3:0]  cap_total;     // 实际捕获条数 1..8
    reg [7:0]  cap_d0, cap_d1, cap_d2, cap_d3, cap_d4, cap_d5, cap_d6, cap_d7;
    reg [19:0] gap_cnt;
    reg        cap_fire;
    reg [7:0]  cap_val;

    always @(posedge sd_clk or negedge rst_n) begin
        if (!rst_n) begin
            cap_st <= 2'd0; idle_cnt <= 23'd0; pre100 <= 13'd0; dur <= 8'd0;
            cap_i <= 3'd0; cap_rd <= 3'd0; cap_total <= 4'd0;
            cap_d0 <= 8'h00; cap_d1 <= 8'h00; cap_d2 <= 8'h00; cap_d3 <= 8'h00;
            cap_d4 <= 8'h00; cap_d5 <= 8'h00; cap_d6 <= 8'h00; cap_d7 <= 8'h00;
            gap_cnt <= 19'd0; cap_fire <= 1'b0; cap_val <= 8'h00;
        end else begin
            cap_fire <= 1'b0;
            if (pre100 == 13'd4999) begin
                pre100 <= 13'd0;
                if (dur != 8'hFE) dur <= dur + 8'd1;   // 饱和 FE => 视为超时(>=25.5ms)
            end else pre100 <= pre100 + 13'd1;

            case (cap_st)
            2'd0: begin // ARM: 静默计数(饱和不回绕), 静默够后遇落沿起捕
                if (!ir_l_s2) idle_cnt <= 23'd0;
                else if (idle_cnt != CAP_ARM_C) idle_cnt <= idle_cnt + 23'd1;
                if (ir_fall && (idle_cnt >= CAP_ARM_C)) begin
                    cap_st <= 2'd1; cap_i <= 3'd0; cap_total <= 4'd0;
                    pre100 <= 13'd0; dur <= 8'd0; idle_cnt <= 23'd0;
                end
            end
            2'd1: begin // 测低区间
                if (ir_rise) begin
                    case (cap_i)
                        3'd0: cap_d0 <= dur; 3'd1: cap_d1 <= dur; 3'd2: cap_d2 <= dur;
                        3'd3: cap_d3 <= dur; 3'd4: cap_d4 <= dur; 3'd5: cap_d5 <= dur;
                        3'd6: cap_d6 <= dur; default: cap_d7 <= dur;
                    endcase
                    cap_total <= {1'b0, cap_i} + 4'd1;
                    pre100 <= 13'd0; dur <= 8'd0;
                    if (cap_i == 3'd7) begin cap_st <= 2'd3; cap_rd <= 3'd0; gap_cnt <= 19'd0; end
                    else begin cap_st <= 2'd2; cap_i <= cap_i + 3'd1; end
                end else if (dur == 8'hFE) begin // 低超时 => 本区间记 FF 收队
                    case (cap_i)
                        3'd0: cap_d0 <= 8'hFF; 3'd1: cap_d1 <= 8'hFF; 3'd2: cap_d2 <= 8'hFF;
                        3'd3: cap_d3 <= 8'hFF; 3'd4: cap_d4 <= 8'hFF; 3'd5: cap_d5 <= 8'hFF;
                        3'd6: cap_d6 <= 8'hFF; default: cap_d7 <= 8'hFF;
                    endcase
                    cap_total <= {1'b0, cap_i} + 4'd1;
                    cap_st <= 2'd3; cap_rd <= 3'd0; gap_cnt <= 19'd0;
                    pre100 <= 13'd0; dur <= 8'd0;
                end
            end
            2'd2: begin // 测高区间
                if (ir_fall) begin
                    case (cap_i)
                        3'd0: cap_d0 <= dur; 3'd1: cap_d1 <= dur; 3'd2: cap_d2 <= dur;
                        3'd3: cap_d3 <= dur; 3'd4: cap_d4 <= dur; 3'd5: cap_d5 <= dur;
                        3'd6: cap_d6 <= dur; default: cap_d7 <= dur;
                    endcase
                    cap_total <= {1'b0, cap_i} + 4'd1;
                    pre100 <= 13'd0; dur <= 8'd0;
                    if (cap_i == 3'd7) begin cap_st <= 2'd3; cap_rd <= 3'd0; gap_cnt <= 19'd0; end
                    else begin cap_st <= 2'd1; cap_i <= cap_i + 3'd1; end
                end else if (dur == 8'hFE) begin // 高超时(含帧尾空闲) => FF 收队
                    case (cap_i)
                        3'd0: cap_d0 <= 8'hFF; 3'd1: cap_d1 <= 8'hFF; 3'd2: cap_d2 <= 8'hFF;
                        3'd3: cap_d3 <= 8'hFF; 3'd4: cap_d4 <= 8'hFF; 3'd5: cap_d5 <= 8'hFF;
                        3'd6: cap_d6 <= 8'hFF; default: cap_d7 <= 8'hFF;
                    endcase
                    cap_total <= {1'b0, cap_i} + 4'd1;
                    cap_st <= 2'd3; cap_rd <= 3'd0; gap_cnt <= 19'd0;
                    pre100 <= 13'd0; dur <= 8'd0;
                end
            end
            default: begin // DRAIN: 每 7ms 一行发完捕获值(显式读 mux, TD 无动态下标)
                if (gap_cnt == DRN_GAP_C) begin
                    gap_cnt  <= 19'd0;
                    cap_fire <= 1'b1;
                    cap_val  <= (cap_rd == 3'd0) ? cap_d0 : (cap_rd == 3'd1) ? cap_d1 :
                                (cap_rd == 3'd2) ? cap_d2 : (cap_rd == 3'd3) ? cap_d3 :
                                (cap_rd == 3'd4) ? cap_d4 : (cap_rd == 3'd5) ? cap_d5 :
                                (cap_rd == 3'd6) ? cap_d6 : cap_d7;
                    if ({1'b0, cap_rd} + 4'd1 >= cap_total) begin
                        cap_st <= 2'd0; idle_cnt <= 23'd0; cap_rd <= 3'd0;
                    end else cap_rd <= cap_rd + 3'd1;
                end else gap_cnt <= gap_cnt + 19'd1;
            end
            endcase
        end
    end

    always @(posedge sd_clk or negedge rst_n) begin
        if (!rst_n) begin tr_s1 <= 3'd0; tr_s2 <= 3'd0; end
        else begin tr_s1 <= sd_tr_dbg; tr_s2 <= tr_s1; end
    end

    reg [28:0] tr_cnt;
    reg        tr_lat, tr_lat_d;
    wire       tr_full = (tr_cnt == TR_STUCK_CLKS[28:0] - 29'd1);

    always @(posedge sd_clk or negedge rst_n) begin
        if (!rst_n) begin
            tr_cnt <= 29'd0;
            tr_lat <= 1'b0;
        end else if (tr_s2 == 3'd0) begin
            tr_cnt <= 29'd0;
            tr_lat <= 1'b0;                 // 回 IDLE: 清锁存, 允许下次再报
        end else if (tr_full) begin
            tr_lat <= 1'b1;                 // 达到阈值: 锁存(保持到回 0)
        end else begin
            tr_cnt <= tr_cnt + 29'd1;
        end
    end

    // ================= 2) sd 域: 统一事件检测(每拍连续) =================
    reg [3:0] st_d;      // state_code 上一拍
    reg [4:0] dbgs_d;    // dbg_state  上一拍
    reg [3:0] skip_d;    // dbg_skip   上一拍
    reg       wavd_d;    // scan_done  上一拍
    reg       oor_d;     // cfg_oor 2FF 上一拍(41-S3)
    reg [2:0] berr_d;    // bmp_error 上一拍(48-S2)
    reg       trunc_d;   // bmp_trunc  上一拍(48-S2)
    reg       ir_e_d;    // ir_key_ev 2FF 上一拍(60-IR-S1)

    always @(posedge sd_clk or negedge rst_n) begin
        if (!rst_n) begin
            st_d <= 4'd0; dbgs_d <= 5'd0; skip_d <= 4'd0; wavd_d <= 1'b0; tr_lat_d <= 1'b0;
            oor_d <= 1'b0; berr_d <= 3'd0; trunc_d <= 1'b0; ir_e_d <= 1'b0;
        end else begin
            st_d     <= sd_state_code;
            dbgs_d   <= sd_dbg_state;
            skip_d   <= sd_dbg_skip;
            wavd_d   <= sd_wav_scan_done;
            tr_lat_d <= tr_lat;
            oor_d    <= oor_s2;
            berr_d   <= sd_bmp_error;
            trunc_d  <= sd_bmp_trunc;
            ir_e_d   <= ir_e_s2;
        end
    end

    // 开机自检: 复位后 SELF_CLKS 个 sd 时钟发一次"通道在线"事件
    reg [23:0] self_cnt;
    reg        self_fired;
    wire       self_hit = (self_cnt == SELF_CLKS[23:0] - 24'd1) && ~self_fired;

    always @(posedge sd_clk or negedge rst_n) begin
        if (!rst_n) begin self_cnt <= 24'd0; self_fired <= 1'b0; end
        else if (self_hit) self_fired <= 1'b1;
        else if (!self_fired) self_cnt <= self_cnt + 24'd1;
    end

    wire hit_wd     = (sd_dbg_state  == 5'h1F) && (dbgs_d != 5'h1F);
    wire hit_skip   = (sd_dbg_skip   != skip_d) && (sd_dbg_skip != 4'd0);
    wire hit_erra   = (sd_state_code == 4'hA ) && (st_d   != 4'hA );
    wire hit_errb   = (sd_state_code == 4'hB ) && (st_d   != 4'hB );
    wire hit_reinit = (sd_state_code == 4'd0 ) && (st_d   != 4'd0 );
    wire hit_tr     = tr_lat & ~tr_lat_d;
    wire hit_wav    = (~sd_wav_scan_done) & wavd_d;
    wire hit_prd    = oor_s2 & ~oor_d;   // 41-S3: 越界电平的上升沿(每次改值至多一发)
    // 48-S2: bmp_trunc 为 1 拍脉冲, 与上一拍取沿防重复; bmp_error 进 IDLE 自清
    // (置码恰可见 1 拍), 沿检每次置码恰记一发。3'd1 = bmp_read 的 ERR_HEADER。
    wire hit_trunc  = sd_bmp_trunc & ~trunc_d;
    wire hit_hdr    = (sd_bmp_error == 3'd1) && (berr_d != 3'd1);
    wire hit_ir     = (ir_e_s2 & ~ir_e_d) | (IR_RAW_DIAG && (diag_fire | cap_fire));

    // 位序: [11]=IR [10]=ERR_HDR [9]=BMP_TRUNC [8]=CFG_PRD [7]=SELF [6]=WAV_ABORT
    //       [5]=TR_STUCK [4]=SD_REINIT [3]=ERR_B [2]=ERR_A [1]=SKIP [0]=WD
    //       (48-S2: 9 槽 -> 11 槽; 60-IR-S1: 11 -> 12 槽)
    wire [11:0] hit_v = {hit_ir, hit_hdr, hit_trunc, hit_prd, self_hit, hit_wav, hit_tr,
                         hit_reinit, hit_errb, hit_erra, hit_skip, hit_wd};

    // ================= 3) sd 域: 每码 BCD 计数(999 饱和) =================
    // 免除法 BCD 递增(与 uart_status_reporter 行号计数器同款写法)
    function [11:0] bcd_inc;
        input [11:0] v;
        reg   c0, c1;
        begin
            c0 = (v[3:0] == 4'd9);
            c1 = c0 && (v[7:4] == 4'd9);
            bcd_inc[3:0]  = c0 ? 4'd0 : (v[3:0] + 4'd1);
            bcd_inc[7:4]  = c0 ? ((v[7:4]  == 4'd9) ? 4'd0 : (v[7:4]  + 4'd1)) : v[7:4];
            bcd_inc[11:8] = c1 ? ((v[11:8] == 4'd9) ? 4'd0 : (v[11:8] + 4'd1)) : v[11:8];
        end
    endfunction

    reg [11:0] c_wd, c_skip, c_erra, c_errb, c_reinit, c_tr, c_wav, c_prd;
    reg [11:0] c_trunc, c_hdr;   // 48-S2: BMP_TRUNC / BMP_ERR_HDR
    reg [11:0] c_ir;             // 60-IR-S1: IR 命令码事件累计(载荷槽计数)
    reg [7:0]  ir_code_lat;      // 60-IR-S1: 最近一次 IR 命令码(选择时的 ev_code 载荷)

    always @(posedge sd_clk or negedge rst_n) begin
        if (!rst_n) begin
            c_wd <= 12'h000; c_skip <= 12'h000; c_erra <= 12'h000; c_errb <= 12'h000;
            c_reinit <= 12'h000; c_tr <= 12'h000; c_wav <= 12'h000; c_prd <= 12'h000;
            c_trunc <= 12'h000; c_hdr <= 12'h000; c_ir <= 12'h000; ir_code_lat <= 8'd0;
        end else begin
            if (hit_wd     && (c_wd     != 12'h999)) c_wd     <= bcd_inc(c_wd);
            if (hit_skip   && (c_skip   != 12'h999)) c_skip   <= bcd_inc(c_skip);
            if (hit_erra   && (c_erra   != 12'h999)) c_erra   <= bcd_inc(c_erra);
            if (hit_errb   && (c_errb   != 12'h999)) c_errb   <= bcd_inc(c_errb);
            if (hit_reinit && (c_reinit != 12'h999)) c_reinit <= bcd_inc(c_reinit);
            if (hit_tr     && (c_tr     != 12'h999)) c_tr     <= bcd_inc(c_tr);
            if (hit_wav    && (c_wav    != 12'h999)) c_wav    <= bcd_inc(c_wav);
            if (hit_prd    && (c_prd    != 12'h999)) c_prd    <= bcd_inc(c_prd);
            if (hit_trunc  && (c_trunc  != 12'h999)) c_trunc  <= bcd_inc(c_trunc);
            if (hit_hdr    && (c_hdr    != 12'h999)) c_hdr    <= bcd_inc(c_hdr);
            if (hit_ir) begin
                if (c_ir != 12'h999) c_ir <= bcd_inc(c_ir);
                // 命令码载荷(事件期间稳定); b2 诊断行放本窗边沿数; b3 捕获行放区间宽度
                ir_code_lat <= IR_RAW_DIAG ? (cap_fire ? cap_val : (diag_fire ? edge_hold : ir_c_s2)) : ir_c_s2;
            end
        end
    end

    // ================= 4) sd 域: 待发码 + 选择 + 四相握手 =================
    reg        h_req;
    reg [7:0]  h_code;
    reg [11:0] h_cnt;
    reg        h_src;                       // 60-IR-S1: 被选槽是否 IR 载荷槽
    reg        req_tgl;
    reg [11:0] pend_v;      // 60-IR-S1: 12 槽(bit11=IR, bit10=ERR_HDR, bit9=BMP_TRUNC)
    reg        ack_tgl;                  // clk 域回沿(声明提前: 下面 ack 同步器要用)
    reg        ack_s1, ack_s2, ack_s3;

    always @(posedge sd_clk or negedge rst_n) begin
        if (!rst_n) begin ack_s1 <= 1'b0; ack_s2 <= 1'b0; ack_s3 <= 1'b0; end
        else begin ack_s1 <= ack_tgl; ack_s2 <= ack_s1; ack_s3 <= ack_s2; end
    end
    wire ack_edge = ack_s2 ^ ack_s3;

    wire sel_any = |pend_v;
    // 优先链(60-IR-S1 起): IR(标定通道, 稀疏用户事件优先出) > PRD > SELF >
    // ERR_HDR/BMP_TRUNC(48-S2 新槽, 图片健康错误优先于计数类) > WD > ERR_A >
    // ERR_B > REINIT > SKIP > WAV > TR
    wire [3:0] sel_idx =
        pend_v[11] ? 4'd11 :
        pend_v[8] ? 4'd8 : pend_v[7] ? 4'd7 : pend_v[10] ? 4'd10 : pend_v[9] ? 4'd9 :
        pend_v[0] ? 4'd0 : pend_v[2] ? 4'd2 : pend_v[3] ? 4'd3 :
        pend_v[4] ? 4'd4 : pend_v[1] ? 4'd1 : pend_v[6] ? 4'd6 : 4'd5;

    wire [11:0] sel_cnt =
        (sel_idx == 4'd0) ? c_wd     :
        (sel_idx == 4'd1) ? c_skip   :
        (sel_idx == 4'd2) ? c_erra   :
        (sel_idx == 4'd3) ? c_errb   :
        (sel_idx == 4'd4) ? c_reinit :
        (sel_idx == 4'd5) ? c_tr     :
        (sel_idx == 4'd6) ? c_wav    :
        (sel_idx == 4'd8) ? c_prd    :
        (sel_idx == 4'd9) ? c_trunc  :
        (sel_idx == 4'd10)? c_hdr    :
        (sel_idx == 4'd11)? c_ir     : 12'h000;      // 7 = SELF: 不计数

    wire [7:0] sel_code =
        (sel_idx == 4'd0) ? 8'h01 :
        (sel_idx == 4'd1) ? 8'h02 :
        (sel_idx == 4'd2) ? 8'h0A :
        (sel_idx == 4'd3) ? 8'h0B :
        (sel_idx == 4'd4) ? 8'h10 :
        (sel_idx == 4'd5) ? 8'h20 :
        (sel_idx == 4'd6) ? 8'h30 :
        (sel_idx == 4'd8) ? 8'h51 :
        (sel_idx == 4'd9) ? 8'h04 :
        (sel_idx == 4'd10)? 8'h11 :
        (sel_idx == 4'd11)? ir_code_lat : 8'h00;     // 60-IR-S1: 载荷槽, 码=命令码

    wire [11:0] sel_clr =
        (sel_idx == 4'd0) ? 12'h001 :
        (sel_idx == 4'd1) ? 12'h002 :
        (sel_idx == 4'd2) ? 12'h004 :
        (sel_idx == 4'd3) ? 12'h008 :
        (sel_idx == 4'd4) ? 12'h010 :
        (sel_idx == 4'd5) ? 12'h020 :
        (sel_idx == 4'd6) ? 12'h040 :
        (sel_idx == 4'd7) ? 12'h080 :
        (sel_idx == 4'd8) ? 12'h100 :
        (sel_idx == 4'd9) ? 12'h200 :
        (sel_idx == 4'd10)? 12'h400 : 12'h800;

    always @(posedge sd_clk or negedge rst_n) begin
        if (!rst_n) begin
            pend_v  <= 12'd0;
            h_req   <= 1'b0;
            h_code  <= 8'h00;
            h_cnt   <= 12'h000;
            h_src   <= 1'b0;
            req_tgl <= 1'b0;
        end else begin
            // 被选中的码清 pending(同拍再次命中则保留 -> 稍后补发一行, 计次不丢)
            if (sel_any && !h_req) pend_v <= (pend_v & ~sel_clr) | hit_v;
            else                   pend_v <= pend_v | hit_v;

            if (sel_any && !h_req) begin
                h_req   <= 1'b1;
                h_code  <= sel_code;
                h_cnt   <= sel_cnt;
                h_src   <= (sel_idx == 4'd11);
                req_tgl <= ~req_tgl;
            end else if (h_req && ack_edge) begin
                h_req <= 1'b0;
            end
        end
    end

    // ================= 5) clk 域: toggle 2FF 捕获 + 保持到 ev_ack =================
    reg        req_s1, req_s2, req_s3, req_s4;
    reg [7:0]  ch_s1, ch_s2;
    reg [11:0] cc_s1, cc_s2;
    reg        src_s1, src_s2;

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            req_s1 <= 1'b0; req_s2 <= 1'b0; req_s3 <= 1'b0; req_s4 <= 1'b0;
            ch_s1 <= 8'h00; ch_s2 <= 8'h00; cc_s1 <= 12'h000; cc_s2 <= 12'h000;
            src_s1 <= 1'b0; src_s2 <= 1'b0;
        end else begin
            req_s1 <= req_tgl; req_s2 <= req_s1; req_s3 <= req_s2; req_s4 <= req_s3;
            ch_s1  <= h_code;  ch_s2  <= ch_s1;
            cc_s1  <= h_cnt;   cc_s2  <= cc_s1;
            src_s1 <= h_src;   src_s2 <= src_s1;
        end
    end

    wire ev_cap = req_s3 ^ req_s4;     // req_tgl 变化 -> 数据已在源域稳定 >=3 clk

    reg ev_sel;

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            ev_sel   <= 1'b0;
            ev_code  <= 8'h00;
            ev_cnt   <= 12'h000;
            ev_src   <= 1'b0;
            ack_tgl  <= 1'b0;
        end else begin
            if (ev_cap) begin
                ev_code <= ch_s2;
                ev_cnt  <= cc_s2;
                ev_src  <= src_s2;
                ev_sel  <= 1'b1;
            end
            if (ev_sel && (ev_ack || !EV_EN)) begin
                ev_sel  <= 1'b0;
                ack_tgl <= ~ack_tgl;        // 四相握手返回沿
            end
        end
    end

    // 注意: ev_req 必须在 ev_ack 生效的同一拍落低 —— 上报器在事件行发完的下一拍
    // 就回到空闲(active=0), 若此时 ev_req 仍为高会立刻重发同一条事件行(重复上报)。
    // ev_ack 与 ev_sel 同域(clk), 组合相与即可, 不引入新时序路径。
    assign ev_req = EV_EN && ev_sel && ~ev_ack;

endmodule
