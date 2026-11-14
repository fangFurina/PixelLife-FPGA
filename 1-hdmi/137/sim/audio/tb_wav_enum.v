`timescale 1ns/1ps
/*********************************************************************
 * tb_wav_enum.v -- P5a Step3 定稿门 TB (30 工程): sd_card_bmp 级 WAV 枚举混合卡
 * 卡镜像 fat32_img_wav.hex (make_fat32_wav.py 生成), 根目录序:
 *   IMG0(640x480) MUSIC1(合法,payload@44) BAD441(44.1k,跳) IMG1(800x600)
 *   MUSIC2(合法,LIST 镜像 payload@78) BITS8(8bit,跳)
 * 断言:
 *   1) 枚举结束(dir_enum_done)后自动 WAV 扫描, scan_done=1, wav_count==2;
 *   2) 曲表: t0 base=MUSIC1 首扇区 skip=44; t1 base=MUSIC2 首扇区 skip=78;
 *   3) 扫描期间图片加载被 enum_hold 拦住(先扫后读第一张图, 无总线冲突);
 *   4) 扫描完成后手动 KEY2 切图回归: 0 -> 1(800x600, 480000 px)。
 * mock: force sd_init_done=1; 读响应线每拍 force 覆盖 sd_card_top 输出
 *       (请求线 dut.sd_sec_read/dut.sd_sec_read_addr 层次引用回读)。
 *********************************************************************/
`timescale 1ns/1ps
module tb_wav_enum;
    reg clk = 0, rst = 1;
    always #10 clk = ~clk;      // 50 MHz

    reg  key_next = 1'b0;       // 45-S2: 事件口(高脉冲=切图一次), 无按键=恒 0
    reg  sw_mode  = 1'b1;       // 手动(防自动轮播干扰)
    wire [3:0] state_code, image_count, image_index;
    wire write_req, write_en, auto_mode, busy;
    wire [31:0] write_data;
    wire [15:0] img_width, img_height;
    wire [4:0] dbg_state;
    wire [3:0] dbg_skip;
    wire sd_ncs, sd_dclk, sd_mosi, wav_scan_done;
    wire [2:0] wav_count;
    reg  write_req_ack = 1'b0;   // 声明提前防隐式线网(实例后置声明冲突)

    // ---- 54-A1 迷你 harness: 控制层 + 存储子系统(照 top.v 接线) ----
    wire        sd_next_req, sd_reload_req, sd_reader_idle, sd_scan_busy;
    wire        sd_load_error;
    wire [3:0]  sd_dbg_skip_bmp;
    wire [15:0] ms_peak;
    media_player_control u_ctrl(
        .clk(clk), .rst(rst),
        .sw_mode(sw_mode), .key_next(key_next), .period_ms(16'd3000),
        .reader_ready(sd_reader_idle), .scan_busy(sd_scan_busy), .aud_busy(1'b0),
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
        .SD_nCS(sd_ncs), .SD_DCLK(sd_dclk), .SD_MOSI(sd_mosi), .SD_MISO(1'b0),
        .image_count(image_count), .image_index(image_index),
        .img_width(img_width), .img_height(img_height),
        .dbg_state(dbg_state),
        .busy(busy),
        .wav_count(wav_count), .wav_scan_done(wav_scan_done),
        // 38 D09-S1: 音频播放器输入全部接常量 0(=非音频模式) -> wav_req=0
        //          => aud_busy=0, SD 读总线 mux 与轮播门控与 36 基线逐字相同(零回归)
        .aud_mode_audio(1'b0), .aud_play_toggle(1'b0), .aud_track_next(1'b0), .aud_track_prev(1'b0),
        .aud_fifo_afull(1'b0),
        .aud_buf_data(), .aud_buf_wr(), .aud_busy(), .aud_state(), .aud_track(),
        .aud_frames(), .aud_err()
    );
    // write_req 握手 mock: 20 拍后回 ack 一拍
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

    // ---- 合成卡镜像 ----
    reg [7:0] mem [0:4_000_000];
    initial begin
        $readmemh("fat32_img_wav.hex", mem);
    end

    // ---- mock SD 读响应: force 覆盖 sd_card_top 输出, 1 字节/拍 ----
    reg tb_valid = 0, tb_end = 0;
    reg [7:0] tb_byte = 0;
    reg busy_r = 0;
    reg [31:0] cur;
    integer bi = 0;
    always @(posedge clk or posedge rst) begin
        if(rst) begin
            busy_r <= 0; tb_valid <= 0; tb_end <= 0; bi <= 0;
        end else begin
            tb_valid <= 0; tb_end <= 0;
            if(!busy_r) begin
                if(dut.sd_sec_read) begin
                    busy_r <= 1; cur <= dut.sd_sec_read_addr; bi <= 0;
                end
            end else if(bi < 512) begin
                tb_byte  <= mem[cur*32'd512 + bi];
                tb_valid <= 1;
                if(bi == 511) tb_end <= 1;
                bi <= bi + 1;
            end else begin
                busy_r <= 0;
            end
        end
    end
    // 每拍覆盖响应线(屏蔽 sd_card_top 对悬空 miso 的垃圾输出)
    always @(posedge clk or posedge rst) begin
        if(rst) begin
            force dut.sd_init_done = 1'b0;
            force dut.sd_sec_read_data_valid = 1'b0;
            force dut.sd_sec_read_data = 8'h00;
            force dut.sd_sec_read_end = 1'b0;
        end else begin
            force dut.sd_init_done = 1'b1;
            force dut.sd_sec_read_data_valid = tb_valid;
            force dut.sd_sec_read_data = tb_byte;
            force dut.sd_sec_read_end = tb_end;
        end
    end

    // ---- helpers ----
    integer errors = 0;
    task expect_eq;
        input [63:0] got, exp;
        input [255:0] tag;
        begin
            if(got !== exp) begin
                errors = errors + 1;
                $display("FAIL %0s: got=%0d exp=%0d", tag, got, exp);
            end
        end
    endtask

    integer pixels = 0;
    always @(posedge clk) if(write_en) pixels = pixels + 1;

    // 手动切图: 45-S2 起 key_next 为事件口, 真实脉宽 = key_input 拉宽的 **8 拍**。
    // 必须按真实宽度驱动: 消费侧是沿检测(S2b), 若回退成电平锁存, 8 拍脉冲会
    // 重复锁存 -> 一次按键连切两张, 下面的 expect_eq(image_index,1) 立刻抓到。
    task press_key2;
        begin
            repeat (8) @(posedge clk); key_next <= 1'b1;
            repeat (8) @(posedge clk); key_next <= 1'b0;
        end
    endtask
    task wait_idle(input integer maxms);
        integer t;
        begin
            // 45-S2: key_next 改事件口后切图即时起效, 先等加载真正启动(离开 state 1),
            // 再等它完成 —— 旧 26ms 按住期间加载已在后台启动, 无此竞态。
            t = 0;
            while((state_code == 4'd1) && t < 100) begin #1_000_000; t = t + 1; end
            t = 0;
            while((state_code != 4'd1) && t < maxms) begin
                #1_000_000;          // 1 ms
                t = t + 1;
            end
            if(state_code != 4'd1) begin
                $display("FAIL wait_idle timeout (code=%0d dbg=%0d)", state_code, dut.u_bmp_read.state);
                errors = errors + 1;
            end
        end
    endtask

    localparam [31:0] MUSIC1_LBA = 32'd2016;  // make_fat32_wav.py 报告
    localparam [31:0] MUSIC2_LBA = 32'd4856;  // 同上
    initial begin
        rst = 1; repeat(6) @(posedge clk); rst = 0;

        // 1) 枚举 + WAV 扫描(枚举结束即扫, 图片首读被 enum_hold 拦住)
        wait_idle(1200);          // 等第一张图加载完成
        // [变体 E] 扫描自首图加载完成后启动(busy ~数百 ms), 显式等 scan_done
        begin : wait_scan integer wt; wt=0;
          while(!wav_scan_done && wt<800) begin #1_000_000; wt=wt+1; end
        end
        expect_eq(wav_scan_done, 1'b1, "scan-done");
        expect_eq(wav_count, 2, "wav-count");
        expect_eq(dut.u_wavscan.t_base0, MUSIC1_LBA, "t0-base");
        expect_eq(dut.u_wavscan.t_skip0, 44, "t0-skip");
        expect_eq(dut.u_wavscan.t_base1, MUSIC2_LBA, "t1-base");
        expect_eq(dut.u_wavscan.t_skip1, 78, "t1-skip");
        expect_eq(image_count, 2, "image-count");
        expect_eq(image_index, 0, "image-0-loaded");
        $display("NOTE image0 %0dx%0d px_total=%0d", img_width, img_height, pixels);

        // 2) 手动切图回归: 0 -> 1 (800x600)
        pixels = 0;
        press_key2;
        wait_idle(1200);
        expect_eq(image_index, 1, "image-1-index");
        expect_eq(pixels, 480000, "image-1-pixels");
        expect_eq(img_width, 800, "image-1-w");
        expect_eq(img_height, 600, "image-1-h");

        if(errors == 0) $display("TB_WAV_ENUM ALL PASS");
        else            $display("TB_WAV_ENUM FAILED errors=%0d", errors);
        $finish;
    end

    initial begin
        #300_000_000;             // 300 ms 看门狗
        $display("TB_WAV_ENUM TIMEOUT code=%0d wav_scan_done=%0d wav_count=%0d bmp_state=%0d",
                 state_code, wav_scan_done, wav_count, dut.u_bmp_read.state);
        $finish;
    end
endmodule
