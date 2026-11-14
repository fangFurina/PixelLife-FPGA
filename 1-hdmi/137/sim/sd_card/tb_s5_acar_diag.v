`timescale 1ns/1ps
/*********************************************************************
 * tb_auto_carousel.v -- 54-A4b3 自动轮播全链 TB(自 tb_wav_real 最小差异派生:
 * 仅 sw_mode=0 + period 200ms + 触发/装载/提交监护; mock/断言骨架原样保留)
 *********************************************************************/
`timescale 1ns/1ps
module tb_s5_acar_diag;
    reg clk = 0, rst = 1;
    always #10 clk = ~clk;      // 50 MHz

    reg  key_next = 1'b0;   // 45-S2: 事件口(高脉冲=切图一次), 无按键=恒 0
    reg  sw_mode  = 1'b0;   // 54-A4b3: 自动轮播(本 TB 主题)
    wire [3:0] state_code, image_count, image_index;
    wire write_req, write_en, auto_mode, busy;
    wire [31:0] write_data;
    wire [15:0] img_width, img_height;
    wire [4:0] dbg_state;
    wire [3:0] dbg_skip;
    wire sd_ncs, sd_dclk, sd_mosi, wav_scan_done;
    wire [2:0] wav_count;
    reg  write_req_ack = 1'b0;

    // ---- 54-A1 迷你 harness: 控制层 + 存储子系统(照 top.v 接线) ----
    wire        sd_next_req, sd_reload_req, sd_reader_idle, sd_scan_busy;
    wire        sd_load_error;
    wire [3:0]  sd_dbg_skip_bmp;
    wire [15:0] ms_peak;
    media_player_control u_ctrl(
        .clk(clk), .rst(rst),
        .sw_mode(sw_mode), .key_next(key_next), .period_ms(16'd200),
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

    reg [7:0] mem [0:19_200_000];
    initial begin
        $readmemh("fat32_img_real.hex", mem);
    end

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

    // 45-S2 起 key_next 为事件口, 真实脉宽 = key_input 拉宽的 **8 拍**(沿消费,
    // 若回退成电平锁存会一次按键连切两张, expect_eq 即抓到)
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
                #1_000_000;
                t = t + 1;
            end
            if(state_code != 4'd1) begin
                $display("FAIL wait_idle timeout (code=%0d dbg=%0d state=%0d)",
                         state_code, dut.u_bmp_read.dbg_state, dut.u_bmp_read.state);
                errors = errors + 1;
            end
        end
    endtask

    localparam [31:0] MUSIC01_LBA = 32'd18590;
    localparam [31:0] MUSIC02_LBA = 32'd18602;
    // ---- 监护: 单 negedge 块采样(posedge 预采样会吃掉 1 拍脉冲的边沿检测) ----
    integer n_trig=0, n_load=0, n_commit=0, n_err=0;
    integer terrors = 0;
    reg busy_m=0, nreq_m=0, rld_m=0;
    reg [3:0] idx_m=0;
    always @(negedge clk) begin
        if (sd_next_req && !nreq_m) begin
            n_trig = n_trig + 1;
            $display("T=%0t TRIG#%0d ms_peak=%0d", $time, n_trig, ms_peak);
        end
        if (busy && !busy_m) begin
            n_load = n_load + 1;
            $display("T=%0t LOAD#%0d tgt=%0d", $time, n_load, dut.u_bmp_read.target_index);
        end
        if (sd_reload_req && !rld_m) begin
            $display("T=%0t RELOAD", $time);
        end
        if (image_index != idx_m) begin
            n_commit = n_commit + 1;
            $display("T=%0t COMMIT#%0d idx=%0d", $time, n_commit, image_index);
        end
        if (dut.u_bmp_read.load_error) begin
            n_err = n_err + 1;
            $display("T=%0t ERR#%0d code=%0d", $time, n_err, dut.u_bmp_read.bmp_error);
        end
        busy_m = busy; nreq_m = sd_next_req; rld_m = sd_reload_req; idx_m = image_index;
    end

    // ---- 59-S5 诊断: 每次装载的缩放后像素流首像素指纹(判"是否串图") ----
    reg [23:0] wfp0, wfp1, wfp2, wfp3;
    integer wfp_n = 0;
    integer wen_cnt = 0;
    always @(posedge clk) if (write_en) wen_cnt = wen_cnt + 1;
    always @(posedge clk) begin
        if (busy && !busy_m) wfp_n = 0;
        if (write_en) begin
            if (wfp_n == 0) wfp0 <= write_data[23:0];
            else if (wfp_n == 1) wfp1 <= write_data[23:0];
            else if (wfp_n == 2) wfp2 <= write_data[23:0];
            else if (wfp_n == 3) wfp3 <= write_data[23:0];
            wfp_n = wfp_n + 1;
        end
        if (!busy && busy_m)
            $display("WFP idx=%0d px=%0d wen_total=%0d fp=%06x %06x %06x %06x",
                     image_index, wfp_n, wen_cnt, wfp0, wfp1, wfp2, wfp3);
    end


    // ---- 探针: 观测总线与像素出口真实活动 ----
    integer wen_total = 0;
    integer busy_falls = 0;
    always @(posedge clk) if (write_en) wen_total = wen_total + 1;
    reg [23:0] f0=0,f1=0,f2=0,f3=0;
    integer fp_n = 0;
    always @(posedge clk) if (write_en) begin
        if (fp_n==0) f0 <= write_data[23:0];
        else if (fp_n==1) f1 <= write_data[23:0];
        else if (fp_n==2) f2 <= write_data[23:0];
        else if (fp_n==3) f3 <= write_data[23:0];
        fp_n = fp_n + 1;
    end
    always @(negedge busy) begin
        busy_falls = busy_falls + 1;
        $display("PROBE t=%0t fall#%0d wen=%0d idx=%0d target=%0d fclus=%0d fsize=%0d cnt=%0d",
                 $time, busy_falls, wen_total, image_index,
                 dut.u_bmp_read.target_index, dut.u_bmp_read.file_cluster,
                 dut.u_bmp_read.file_size, dut.u_bmp_read.image_count);
        fp_n = 0;
    end

    // 周期快照(每 300ms): 看计时器内部到底卡在哪
    always begin
        #300_000_000;
        $display("T=%0t SNAP auto=%b gateR=%b gateS=%b gateA=%b ms_div=%0d ms_cnt=%0d mode_lvl=%b ready=%0d",
                 $time/1000, u_ctrl.auto_mode_r, u_ctrl.gate_ready_q, u_ctrl.gate_scan_q,
                 u_ctrl.gate_aud_q, u_ctrl.ms_div, u_ctrl.ms_cnt, u_ctrl.mode_lvl, sd_reader_idle);
    end

    integer i0;
    initial begin
        rst = 1; repeat(6) @(posedge clk); rst = 0;
        wait_idle(1200);
        begin : wait_scan0 integer wt; wt=0;
          while(!wav_scan_done && wt<800) begin #1_000_000; wt=wt+1; end
        end
        $display("ENUM done: count=%0d wav=%0d idx=%0d", image_count, wav_count, image_index);
        // 浸泡 3.5s(自动 200ms 周期 ≈ 15+ 张提交; 卡内 8 张循环, 勿等具体图号)
        #3_500_000_000;
        $display("SNAP auto=%b gate_r=%b gate_s=%b gate_a=%b ms_div=%0d ms_cnt=%0d pms=%0d mode_lvl=%b",
                 u_ctrl.auto_mode_r, u_ctrl.gate_ready_q, u_ctrl.gate_scan_q, u_ctrl.gate_aud_q,
                 u_ctrl.ms_div, u_ctrl.ms_cnt, 200, u_ctrl.mode_lvl);
        $display("SUMMARY n_trig=%0d n_load=%0d n_commit=%0d n_err=%0d", n_trig, n_load, n_commit, n_err);
        if (n_load < n_trig - 1) begin
            terrors = terrors + 1;
            $display("FAIL silent-triggers: trig=%0d load=%0d (隔次被吃复现)", n_trig, n_load);
        end
        if (n_err != 0) begin
            terrors = terrors + 1;
            $display("FAIL unexpected errors=%0d", n_err);
        end
        if (terrors == 0) $display("TB_AUTO_CAROUSEL: ALL PASS");
        else              $display("TB_AUTO_CAROUSEL: %0d ERRORS", terrors);
        $finish;
    end

    initial begin
        repeat (50) #100_000_000;   /* 5s 看门狗(拆分避免 >32bit 字面量) */
        $display("TB_WAV_REAL TIMEOUT code=%0d wav_scan_done=%0d wav_count=%0d bmp_state=%0d",
                 state_code, wav_scan_done, wav_count, dut.u_bmp_read.state);
        $finish;
    end
endmodule
