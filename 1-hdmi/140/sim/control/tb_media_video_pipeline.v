`timescale 1ns/1ps
/*********************************************************************
 * tb_media_video_pipeline.v -- 54-A4 显示链集成层单元 TB
 * 背景: A4 板级"图片全黑但 OSD/字幕/信息条正常"(用户实测) —— 帧读通路
 * (frame_read_write -> pipeline -> video_delay -> blend -> 编码器)无任何
 * TB 覆盖(39 组回归里 pipeline 从未被编译)。本 TB mock 帧读通道
 * (read_req 应答 + read_en 次拍回填递增图案), 直接验证 pipeline 内:
 *   A1 帧读请求发起(video_timing_data 活)
 *   A2 时序输出翻转(hs/vs/de 活)
 *   A3 回填图案经 video_delay 出现在 vout_data(像素通路活, de 期非恒 0)
 *   A4 开机判据链(load_active_v 脉冲 -> wrote_seen -> boot_pic_ready ->
 *      boot_intro 走完 -> rgb_enc 透出底层画面)
 * mock 纪律: read_en 消费侧驱动(帧写源码注释"read_data valid next clock"),
 *   mock 在 read_en 拍的次拍给数据。
 *********************************************************************/
module tb_media_video_pipeline;
    reg video_clk = 0;
    always #12.5 video_clk = ~video_clk;   // 40 MHz
    reg rst_pix_n = 0;

    reg         read_req_ack = 0;
    reg  [31:0] read_data = 32'h0;
    reg         load_active_v = 0;
    reg  [3:0]  sw = 4'b0010;              // SW2=sw[1]=1(拨下=1)= legacy 档(首版 0100 设错位)
    reg         mode_audio_v = 0;          // 图像模式(字幕开)
    reg         spec_stb = 0;
    reg  signed [15:0] spec_l = 0, spec_r = 0;
    reg         spec_idle = 0;
    reg  [3:0]  bright_lvl = 4'd5, contrast_lvl = 4'd5;   // 中性档
    reg  [15:0] imgw_v = 16'd640, imgh_v = 16'd480;

    wire        read_req;
    wire        read_en;
    wire        hs_out, vs_out, de_out;
    wire [11:0] vga_data12;
    wire [23:0] rgb_enc;
    wire        hs_s, vs_s, de_s;
    wire [10:0] hpos_s, vpos_s;
    wire        tr_swap, tr_slide_active, legacy_mode, disp_region;
    wire [9:0]  tr_slide_k;
    wire [2:0]  tr_dbg;
    wire [10:0] vpos_r;
    wire [23:0] vout_data;

    media_video_pipeline #(.SPECTRUM_EN(1)) dut(
        .video_clk(video_clk), .rst_pix_n(rst_pix_n),
        .read_req(read_req), .read_req_ack(read_req_ack),
        .read_en(read_en), .read_data(read_data),
        .load_active_v(load_active_v),
        .sw(sw), .mode_audio_v(mode_audio_v),
        .spec_stb(spec_stb), .spec_l(spec_l), .spec_r(spec_r), .spec_idle(spec_idle),
        .bright_lvl(bright_lvl), .contrast_lvl(contrast_lvl),
        .imgw_v(imgw_v), .imgh_v(imgh_v),
        .hs_out(hs_out), .vs_out(vs_out), .de_out(de_out), .vga_data12(vga_data12),
        .rgb_enc(rgb_enc), .hs_s(hs_s), .vs_s(vs_s), .de_s(de_s),
        .hpos_s(hpos_s), .vpos_s(vpos_s),
        .tr_swap(tr_swap), .tr_slide_active(tr_slide_active), .tr_slide_k(tr_slide_k),
        .legacy_mode(legacy_mode), .disp_region(disp_region), .vpos_r(vpos_r),
        .tr_dbg(tr_dbg)
    );

    // ---- mock 帧读通道 ----
    // read_req -> 1 拍后 ack(真实 frame_read_write 语义: req 保持到 ack)
    always @(posedge video_clk) read_req_ack <= read_req;
    // read_en 消费侧驱动: 数据次拍有效, 给可辨识递增图案
    reg [23:0] pattern = 24'h000001;
    always @(posedge video_clk) begin
        if (read_en) begin
            pattern <= pattern + 24'h3;              // 步进 3 保证低位翻动
            read_data <= {pattern, 8'h00};           // [31:8] = video_delay 取的字节
        end
    end

    integer errors = 0;
    integer n_req = 0;
    integer n_ren = 0;
    integer n_rd_nonzero = 0;
    always @(posedge video_clk) if (read_en) n_ren = n_ren + 1;
    always @(posedge video_clk) if (read_data[31:8] != 24'h0) n_rd_nonzero = n_rd_nonzero + 1;
    integer de_nonzero_vout = 0;     // de 期 vout_data 非零拍数
    integer de_total = 0;
    integer de_nonzero_enc = 0;      // de 期 rgb_enc 非零拍数(boot 后)
    always @(posedge video_clk) begin
        if (read_req) n_req = n_req + 1;
        if (de_out) begin
            de_total = de_total + 1;
            // 54-A4 修复: pipeline 的像素输出是 vga_data12(12bit 拼装), 没有名为
            // vout_data 的端口 —— 初版断言对象写成了 TB 里一根悬空 wire = 假 FAIL。
            if (vga_data12 != 12'h0) de_nonzero_vout = de_nonzero_vout + 1;
        end
        if (de_s) begin
            if (rgb_enc != 24'h0) de_nonzero_enc = de_nonzero_enc + 1;
        end
    end

    task expect_true;
        input cond;
        input [255:0] tag;
        begin
            if (!cond) begin
                errors = errors + 1;
                $display("FAIL %0s", tag);
            end
        end
    endtask

    integer i;
    initial begin
        repeat (20) @(posedge video_clk);
        rst_pix_n = 1;

        // ---- 模拟一次装载(开机判据链需要): active 拉高 200us 再放 ----
        #300_000;                        // 300us: 让首帧时序跑起来
        load_active_v = 1'b1;
        #200_000;
        load_active_v = 1'b0;

        // ---- 跑 5 帧(每帧 16.7ms) ----
        for (i = 0; i < 5; i = i + 1)
            #16_700_000;

        // ==== 断言 ====
        expect_true(n_req > 0,                      "A1-read-req-issued");
        expect_true(legacy_mode === 1'b1,           "A2a-legacy-selected");
        expect_true(disp_region === 1'b0,           "A2b-disp-region-stable");
        expect_true(de_total > 100000,              "A2c-de-toggling");
        // 像素通路: de 期 vout_data 必须大量非零(mock 图案回填)
        expect_true(de_nonzero_vout > de_total / 2, "A3-vout-data-flowing");
        $display("NOTE de_total=%0d vout_nonzero=%0d enc_nonzero=%0d n_req=%0d n_ren=%0d",
                 de_total, de_nonzero_vout, de_nonzero_enc, n_req, n_ren);
        $display("DBG legacy=%b sw2=%b vtd_req=%b vtd_en=%b de0=%b img0=%b",
                 legacy_mode, dut.sw_s2, dut.video_read_req, dut.video_read_en,
                 dut.de_0, dut.img_0);
        $display("DBG2 n_rd_nonzero=%0d vrd=%h delay_vout_r=%h pat=%h",
                 n_rd_nonzero, dut.video_read_data, dut.video_delay_m0.vout_data_r, pattern);
        expect_true(legacy_mode === 1'b1, "A2a-recheck");
        // 开机判据链: boot 过后 rgb_enc 应透出底层画面(de 期非零)
        expect_true(de_nonzero_enc > de_total / 4,  "A4-rgb-enc-flowing");

        if (errors == 0) $display("TB_MEDIA_VIDEO_PIPELINE: ALL PASS");
        else             $display("TB_MEDIA_VIDEO_PIPELINE: %0d ERRORS", errors);
        $finish;
    end

    initial begin
        #120_000_000;    // 120ms 看门狗
        $display("TB_MEDIA_VIDEO_PIPELINE TIMEOUT de_total=%0d n_req=%0d", de_total, n_req);
        $finish;
    end
endmodule
