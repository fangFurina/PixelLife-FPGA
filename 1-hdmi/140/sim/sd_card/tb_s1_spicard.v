`timescale 1ns/1ps
/*********************************************************************
 * tb_s1_spicard.v -- 60-S1: SD 重初始化根因猎捕 TB(自 tb_auto_carousel 派生)
 *
 * ★ 与既有全部 TB 的本质区别: 本 TB **不 force 驱动输出** —— 真实驱动栈
 *   (sd_card_bmp 内 u_sd = sd_card_top = 驱动 FSM + sd_card_cmd + spi_master)
 *   第一次被完整仿真, 卡侧 = SPI 级行为 mock(mode3 字节串行, R1/令牌/512B+CRC)。
 *   既有 TB 在驱动边界 force(1 字节/拍), CMD 层从未被仿真过 = 风暴从未复现的
 *   结构性原因(60-S1 预分析 2026-09-20)。
 *
 * Stage A(默认): 干净卡 + 自动轮播装载模式 ⇒ 判据 = n_reinit==0
 *   (主机模式对规格行为卡应当干净; 不干净 = 主机自病, 直接命中根因)。
 * Stage B(-gFAULT_MODE=1 -gFAULT_NTH=4): 前 FAULT_NTH 次 CMD17 的 R1 改
 *   0x01(idle 位错, MSB=0 但 !=0) ⇒ 驱动 4 连重试全踩中 ⇒ S_ERR ⇒ 重初始化
 *   —— 验证"R1 错×4 + 低速重初始化"与板级 +0.97~1.5s 代价算术的签名匹配。
 *
 * 判别字段(错误行): cl_tok ⇒ S_ERR 两入口二选一(R1 错: tok≈0 / 令牌超时: ≈100M)。
 * 运行: vsim -c -lib work_s1spi tb_s1_spicard -do "run -all; quit -f"
 *********************************************************************/
`timescale 1ns/1ps
module tb_s1_spicard;
    reg clk = 0, rst = 1;
    always #10 clk = ~clk;      // 50 MHz

    reg  key_next = 1'b0;
    reg  sw_mode  = 1'b0;       // 自动轮播
    wire [3:0] state_code, image_count, image_index;
    wire write_req, write_en, auto_mode, busy;
    wire [31:0] write_data;
    wire [15:0] img_width, img_height;
    wire [4:0] dbg_state;
    wire [3:0] dbg_skip;
    wire sd_ncs, sd_dclk, sd_mosi, wav_scan_done;
    wire [2:0] wav_count;
    wire sd_miso;
    reg  write_req_ack = 0;

    wire        sd_next_req, sd_reload_req, sd_reader_idle, sd_scan_busy;
    wire        sd_load_error;
    wire [3:0]  sd_dbg_skip_bmp;
    wire [15:0] ms_peak;
    // ---- Stage A2 音频常载(声明必须先于实例连线, 否则隐式 wire 抢名) ----
    reg  aud_mode = 1'b0, aud_play = 1'b0;
    wire aud_busy_w;
    reg [11:0] fill = 0;
    reg [10:0] dcnt = 0;
    wire afull_w = (fill >= 12'd500);
    media_player_control u_ctrl(
        .clk(clk), .rst(rst),
        .sw_mode(sw_mode), .key_next(key_next), .period_ms(16'd200),
        .reader_ready(sd_reader_idle), .scan_busy(sd_scan_busy), .aud_busy(aud_busy_w),
        .load_error(sd_load_error), .image_index(image_index),
        .dbg_skip_bmp(sd_dbg_skip_bmp),
        .next_req(sd_next_req), .reload_req(sd_reload_req),
        .auto_mode(auto_mode), .dbg_skip(dbg_skip), .ms_peak_o(ms_peak)
    );
    sd_card_bmp dut(
        .theme_play(1'b0),.theme_track(2'd0),.theme_track_load(1'b0),
        .theme_track_sel_valid(1'b0),.theme_track_sel(2'd0),   // 75-a2 tie(TB 无主题链)
        .clk(clk), .rst(rst),
        .next_req(sd_next_req), .reload_req(sd_reload_req),
        .reader_idle(sd_reader_idle), .scan_busy(sd_scan_busy),
        .load_error(sd_load_error), .dbg_skip_bmp(sd_dbg_skip_bmp),
        .state_code(state_code),
        .write_req(write_req), .write_req_ack(write_req_ack),
        .write_en(write_en), .write_data(write_data),
        .SD_nCS(sd_ncs), .SD_DCLK(sd_dclk), .SD_MOSI(sd_mosi), .SD_MISO(sd_miso),
        .image_count(image_count), .image_index(image_index),
        .img_width(img_width), .img_height(img_height),
        .dbg_state(dbg_state),
        .busy(busy),
        .wav_count(wav_count), .wav_scan_done(wav_scan_done),
        // 60-S1 Stage A2: 音频常载(板上 DJ 形态) —— mode_audio+play 拉起后
        // wsp 经音频通道持续读歌, 与装载 episode 在仲裁器上真实交错
        .aud_mode_audio(aud_mode), .aud_play_toggle(aud_play), .aud_track_next(1'b0), .aud_track_prev(1'b0),
        .aud_fifo_afull(afull_w),
        .aud_buf_data(), .aud_buf_wr(), .aud_busy(aud_busy_w), .aud_state(), .aud_track(),
        .aud_frames(), .aud_err()
    );
    // ---- 音频 FIFO 水位模型: 写侧 +1/字, 消费侧 ~48kHz 字速率抽走 ----
    always @(posedge clk or posedge rst) begin
        if(rst) begin fill <= 0; dcnt <= 0; end
        else begin
            if(dcnt >= 11'd1041) dcnt <= 0; else dcnt <= dcnt + 11'd1;
            if(dcnt == 11'd1041 && fill > 0) fill <= fill - 12'd1;
            else if(dut.aud_buf_wr && fill < 12'd4095) fill <= fill + 12'd1;
        end
    end

    // ---- 写侧应答(照 tb_auto_carousel: write_req 拉高 20 拍后应答) ----
    reg [5:0] ack_cnt = 0;
    always @(posedge clk or posedge rst) begin
        if(rst) begin ack_cnt <= 0; write_req_ack <= 0; end
        else if(write_req) begin
            if(ack_cnt == 6'd20) begin write_req_ack <= 1'b1; ack_cnt <= 0; end
            else begin ack_cnt <= ack_cnt + 6'd1; write_req_ack <= 1'b0; end
        end else begin
            write_req_ack <= 1'b0; ack_cnt <= 0;
        end
    end

    // ---- SPI 级 mock 卡 ----
    spi_card u_card(
        .SD_nCS(sd_ncs), .SD_DCLK(sd_dclk), .SD_MOSI(sd_mosi), .SD_MISO(sd_miso),
        .rst(rst)
    );

    //================================================================
    // 主机侧取证(层级探针: dut.u_sd = sd_card_top)
    //================================================================
    integer n_cmd = 0, n_err = 0, n_reinit = 0;
    reg cmd_req_m = 0, err_m = 0, init_m = 0;
    reg [47:0] last_cmd = 0;
    // ---- 驱动 DLY 态探针(核阶梯实际时长) ----
    reg dly_m = 0;
    always @(posedge clk) begin
        if (dut.u_sd.sd_card_sec_read_write_m0.state == 5'd19 && !dly_m) begin
            dly_m <= 1'b1;
            $display("[%0t] DLY enter retry=%0d thr=%0d",
                $time, dut.u_sd.sd_card_sec_read_write_m0.cmd17_retry,
                32'd12_500_000 << dut.u_sd.sd_card_sec_read_write_m0.cmd17_retry);
        end else if (dut.u_sd.sd_card_sec_read_write_m0.state != 5'd19) begin
            if (dly_m) $display("[%0t] DLY exit (timer=%0d)",
                $time, dut.u_sd.sd_card_sec_read_write_m0.timer);
            dly_m <= 1'b0;
        end
    end
    // ---- 主机侧字节级取证(+dbg_spi 打开): spi_master 每字节完成打一行(前 40 字节) ----
    integer hbytes = 0;
    always @(posedge clk) begin
        if (dut.u_sd.spi_master_m0.wr_ack && hbytes < 40 && $test$plusargs("dbg_spi")) begin
            hbytes = hbytes + 1;
            $display("[%0t] HOST<%0d> miso_shift=%b ncs=%b",
                     $time, hbytes, dut.u_sd.spi_master_m0.MISO_shift, dut.u_sd.SD_nCS);
        end
    end
    always @(posedge clk or posedge rst) begin
        if(rst) begin cmd_req_m <= 0; err_m <= 0; init_m <= 0; end
        else begin
            cmd_req_m <= dut.u_sd.cmd_req;
            err_m     <= dut.u_sd.cmd_req_error;
            init_m    <= dut.u_sd.sd_init_done;
            if(dut.u_sd.cmd_req && !cmd_req_m) begin
                n_cmd = n_cmd + 1;
                last_cmd <= dut.u_sd.cmd;
            end
            if(dut.u_sd.cmd_req_error && !err_m) begin
                n_err = n_err + 1;
                $display("[%0t] *** CMD_ERR #%0d cl_state=%0d cl_tok=%0d cl_bcnt=%0d drv_state=%0d retry=%0d cmd=%h",
                    $time, n_err,
                    dut.u_sd.sd_card_cmd_m0.state, dut.u_sd.sd_card_cmd_m0.tok_timer,
                    dut.u_sd.sd_card_cmd_m0.byte_cnt,
                    dut.u_sd.sd_card_sec_read_write_m0.state,
                    dut.u_sd.sd_card_sec_read_write_m0.cmd17_retry, last_cmd);
            end
            if(!dut.u_sd.sd_init_done && init_m) begin
                n_reinit = n_reinit + 1;
                $display("[%0t] *** REINIT #%0d (sd_init_done fall)", $time, n_reinit);
            end
        end
    end

    // ---- 轮播监护(照 tb_auto_carousel, negedge 单块采样) ----
    integer n_trig=0, n_load=0, n_commit=0, n_errb=0;
    reg busy_m=0, nreq_m=0, rld_m=0;
    reg [3:0] idx_m=0;
    always @(negedge clk) begin
        if (sd_next_req && !nreq_m) begin
            n_trig = n_trig + 1;
            $display("[%0t] TRIG#%0d", $time, n_trig);
        end
        if (busy && !busy_m) begin
            n_load = n_load + 1;
            $display("[%0t] LOAD#%0d tgt=%0d", $time, n_load, dut.u_bmp_read.target_index);
        end
        if (sd_reload_req && !rld_m) $display("[%0t] RELOAD", $time);
        if (image_index != idx_m) begin
            n_commit = n_commit + 1;
            $display("[%0t] COMMIT#%0d idx=%0d", $time, n_commit, image_index);
        end
        if (dut.u_bmp_read.load_error) begin
            n_errb = n_errb + 1;
            $display("[%0t] BMP_ERR#%0d code=%0d", $time, n_errb, dut.u_bmp_read.bmp_error);
        end
        busy_m = busy; nreq_m = sd_next_req; rld_m = sd_reload_req; idx_m = image_index;
    end

    integer terrors = 0;
    integer i0;
    initial begin
        rst = 1; repeat(6) @(posedge clk); rst = 0;
        // 等真实驱动初始化(SPI 低速档) + fss 首扫 + bmp 枚举 + wav 重扫
        i0 = 0;
        while(!dut.u_sd.sd_init_done && i0 < 4000) begin #100_000; i0 = i0 + 1; end
        if(!dut.u_sd.sd_init_done) $display("FAIL sd_init_done never rose");
        i0 = 0;
        while(!wav_scan_done && i0 < 12000) begin #100_000; i0 = i0 + 1; end
        $display("ENUM done: count=%0d wav=%0d idx=%0d t=%0t",
                 image_count, wav_count, image_index, $time);
        // 音频开播(Stage A2: 装载与音频真实交错)
        aud_mode = 1'b1; aud_play = 1'b1;
        $display("[%0t] AUDIO ON (mode_audio=1 play=1)", $time);
        // 自动轮播浸泡(period=200ms 压缩应力, 装载背靠背) —— 大延迟拆分避免 32bit 回绕
        repeat (2500) #1_000_000;
        $display("SUMMARY n_cmd=%0d n_err=%0d n_reinit=%0d n_trig=%0d n_load=%0d n_commit=%0d n_bmperr=%0d",
                 n_cmd, n_err, n_reinit, n_trig, n_load, n_commit, n_errb);
        if (n_reinit != 0) begin
            terrors = terrors + 1;
            $display("FAIL reinit-storm: n_reinit=%0d (Stage A 干净卡不应重初始化)", n_reinit);
        end
        if (n_errb != 0) begin
            terrors = terrors + 1;
            $display("FAIL unexpected bmp errors=%0d", n_errb);
        end
        if (n_load < n_trig - 1) begin
            terrors = terrors + 1;
            $display("FAIL silent-triggers: trig=%0d load=%0d", n_trig, n_load);
        end
        if (terrors == 0) $display("TB_S1_SPICARD: ALL PASS");
        else              $display("TB_S1_SPICARD: %0d ERRORS", terrors);
        $finish;
    end

    initial begin
        repeat (16000) #500_000;   /* 8s 看门狗(拆分避免 >32bit 字面量) */
        $display("TIMEOUT t=%0t state=%0d dbg=%0d n_err=%0d n_reinit=%0d",
                 $time, state_code, dbg_state, n_err, n_reinit);
        $finish;
    end
endmodule

//================================================================
// SPI 级 SD 卡行为模型(SPI mode 3: 主机上升沿采样/下降沿换相)
//  应答: R1 前涂 N_CR 字节 0xFF; CMD17 = R1 0x00 + NAC 字节 0xFF +
//  令牌 0xFE + 512 数据 + 2 CRC。镜像 = fat32_img_real.hex(字节编址,
//  与 tb_auto_carousel 同约定 byte=mem[LBA*512+off])。
//  注错: -gFAULT_MODE=1 = 前 FAULT_NTH 次 CMD17 的 R1 改 0x01(MSB=0 非 0x00
//        = 驱动 R1 错路径, 4 连重试全踩中才 S_ERR, 一击一重初始化);
//        -gFAULT_MODE=2 = 同窗口令牌前填充加 FAULT_TOK_DELAY 字节(<2s 不超时,
//        用于验证 tok_timer 口径)。
//  R1 非零即收口(真卡语义: busy 应答后回 idle 等重试), 不续发数据流。
//================================================================
module spi_card #(
    parameter N_CR_BYTES      = 2,
    parameter NAC_BYTES       = 2,
    parameter integer FAULT_MODE = 0,
    parameter integer FAULT_NTH  = 4,
    parameter integer FAULT_TOK_DELAY = 4000,
    parameter CARD_SECTORS    = 37500
)(
    input  wire SD_nCS,
    input  wire SD_DCLK,
    input  wire SD_MOSI,
    output reg  SD_MISO,
    input  wire rst
);
    reg [7:0] cmem [0:19_199_999];
    initial $readmemh("fat32_img_real.hex", cmem);
    // ---- CMD17 地址审计: 全量落文件 + 异常(X/越界)即时上屏并按真卡语义惩罚 ----
    integer addr_log;
    reg resp_illegal = 0;
    initial begin
        addr_log = $fopen("s1_addr.log", "w");
    end

    reg [2:0]  rbits = 0;
    reg [7:0]  rbyte = 0;
    wire [7:0] rx_complete = {rbyte[6:0], SD_MOSI};   // 8 采满后的字节(首收位=MSB)
    localparam P_IDLE=2'd0, P_CMD=2'd1, P_RESP=2'd2;
    reg [1:0]  phase = P_IDLE;
    reg [5:0]  cmd_idx = 0;
    reg [31:0] cmd_arg = 0;
    reg [2:0]  cbytes = 0;          // 命令剩余字节(4 arg + 1 crc)
    integer    n_cmd17 = 0;
    reg        fault_now = 0;

    // TX 程序(step 语义见 step_next; 全阻塞, 仅下降沿块驱动)
    integer    step = 0;      // 0=idle 1=NCR 2=R1 3=NAC 4=令牌 5=数据 6=CRC
    integer    s_left = 0;
    reg [7:0]  tx_byte = 8'hFF;
    integer    tbits = 0;
    reg [31:0] rd_addr = 0;
    integer    rd_off = 0;
    integer    dbg_n = 0;

    function [7:0] resp_r1(input [5:0] idx);
        begin
            case(idx)
                6'd0, 6'd8, 6'd55: resp_r1 = 8'h01;   // 卡在 idle 态, 驱动期望 0x01
                default:           resp_r1 = 8'h00;   // CMD41/16/17: ready = 0x00
            endcase
        end
    endfunction

    task step_load; begin
        case(step)
            0, 1, 3: tx_byte = 8'hFF;
            2:       tx_byte = resp_illegal            ? 8'h20 :      // 地址错(R1 bit5)
                              (fault_now ? 8'h01 : resp_r1(cmd_idx)); // 注错=0x01 idle 位错
            4:       tx_byte = 8'hFE;
            5: begin
                tx_byte = cmem[rd_addr*512 + rd_off];
                if (^tx_byte === 1'bx) tx_byte = 8'hA5;      // 镜像外垫形
                rd_off = rd_off + 1;
            end
            6:       tx_byte = 8'h00;
            default: tx_byte = 8'hFF;
        endcase
    end endtask

    task step_next; begin            // 字节界: 当前步发完 -> 进下一步并装首字节
        case(step)
            1: begin step = 2; s_left = 1; end
            2: begin                          // R1 发完
                if(cmd_idx == 6'd17 && !fault_now && !resp_illegal) begin
                    step   = 3;
                    s_left = (FAULT_MODE==2 && n_cmd17 <= FAULT_NTH)
                             ? NAC_BYTES + FAULT_TOK_DELAY : NAC_BYTES;
                end else begin
                    step = 0; s_left = 0;     // R1 错/非读命令: 应答收口
                end
            end
            3: begin step = 4; s_left = 1; end
            4: begin step = 5; s_left = 512; rd_off = 0; end
            5: begin step = 6; s_left = 2; end
            6: begin step = 0; s_left = 0; end
            default: step = 0;
        endcase
        if(step != 0) step_load;
    end endtask

    task cmd_exec; begin             // 命令 6 字节收齐(上升沿块调用)
        case(cmd_idx)
            6'd17: begin
                n_cmd17  = n_cmd17 + 1;
                rd_addr  = cmd_arg;
                fault_now = (FAULT_MODE==1 && n_cmd17 <= FAULT_NTH);
                resp_illegal = (^cmd_arg === 1'bx) || (cmd_arg >= CARD_SECTORS);
                $fdisplay(addr_log, "%0t %0d %h", $time, n_cmd17, cmd_arg);
                if (resp_illegal && (FAULT_MODE == 0))
                    $display("[%0t] CARD: *** SUSPECT CMD17#%0d arg=%h (越界/X/保留区)",
                             $time, n_cmd17, cmd_arg);
            end
            default: fault_now = 0;
        endcase
        if (dbg_n < 12 || cmd_idx == 6'd17)
            $display("[%0t] CARD: cmd=%0d arg=%0d n17=%0d", $time, cmd_idx, cmd_arg, n_cmd17);
        dbg_n = dbg_n + 1;
        step   = 1;
        s_left = N_CR_BYTES;
        tbits  = 0;
        step_load;
    end endtask

    // ---- RX: 上升沿采样 ----
    always @(posedge SD_DCLK or posedge rst) begin
        if(rst) begin
            rbits <= 0; phase <= P_IDLE;
        end else if(SD_nCS) begin
            rbits <= 0;
        end else begin
            rbyte <= rx_complete;
            rbits <= rbits + 3'd1;
            if(rbits == 3'd7) begin
                if(phase == P_IDLE) begin
                    if(rx_complete[7] == 1'b0) begin        // 命令起始(MSB=0)
                        phase   <= P_CMD;
                        cmd_idx <= rx_complete[5:0];
                        cbytes  <= 3'd5;                    // 4 arg + 1 crc
                    end
                end else if(phase == P_CMD) begin
                    if(cbytes > 3'd1) begin
                        cbytes  <= cbytes - 3'd1;
                        cmd_arg <= {cmd_arg[23:0], rx_complete};
                    end else begin
                        phase <= P_RESP;
                        cmd_exec;
                    end
                end
            end
        end
    end
    // 应答程序发完 -> 回 IDLE 等下一条命令(下降沿块所有权的 step, 此处只读)
    always @(posedge SD_DCLK) begin
        if(!SD_nCS && phase == P_RESP && step == 0) phase <= P_IDLE;
    end

    // ---- TX: 下降沿换相(全阻塞, 本块独占 step/s_left/tx_byte/tbits) ----
    integer dbg_edges = 0;
    always @(negedge SD_DCLK or posedge rst) begin
        if(rst) begin
            SD_MISO = 1'b1; step = 0; s_left = 0; tbits = 0; tx_byte = 8'hFF;
        end else if(SD_nCS) begin
            SD_MISO = 1'b1; step = 0; s_left = 0; tbits = 0; phase = P_IDLE;
        end else if(step == 0) begin
            SD_MISO = 1'b1;
        end else begin
            SD_MISO = tx_byte[7];
            if (dbg_edges < 40 && $test$plusargs("dbg_spi")) begin
                $display("[%0t] CARD> step=%0d tb=%b tbits=%0d sl=%0d mosi=%b",
                         $time, step, tx_byte, tbits, s_left, SD_MOSI);
                dbg_edges = dbg_edges + 1;
            end
            tx_byte = {tx_byte[6:0], 1'b1};
            if(tbits >= 7) begin
                tbits  = 0;
                s_left = s_left - 1;
                if(s_left <= 0) step_next;
                else            step_load;
            end else begin
                tbits = tbits + 1;
            end
        end
    end
endmodule
