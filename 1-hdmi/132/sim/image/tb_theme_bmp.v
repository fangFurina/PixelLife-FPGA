`timescale 1ns/1ps
/*********************************************************************
 * tb_theme_bmp.v -- 75-a2 主题图片索引 TB(bmp_read 寄宿解析, 仅枚举阶段)
 *
 * CONTROLLED_LOAD=1 时 bmp_read 枚举完成即停 ST_IDLE(不自动起载, 不需要
 * streamer/SD 模型); 表口 TB 直供, 验证枚举期主题绑定(规划 §九):
 *   B1 乱序齐备  : 目录顺序 T3,T0,T2,T1 -> 101-a2-05 起主题图按 tid 归一分槽
 *                   (槽=th_id), theme_bank/bank_theme 双向恒等 0..3(与目录序解耦)
 *   B2 缺 T2     : found=1101, bank_theme2=4(T3 落 tid3 槽, tid2 槽空)
 *   B3 重复 T1   : dup[1]=1, 绑定取首件
 *   B4 非主题 BMP: 排主题图后, 不产生绑定记录, 空槽 bank_theme=4
 * 判据: !== 抓 X; FAIL 计数 + TEST_PASS/TEST_FAIL。
 *********************************************************************/
module tb_theme_bmp;
    reg  clk = 0, rst = 1;
    always #10 clk = ~clk;

    integer errors = 0;

    // ---- 表口(TB 直接供表) ----
    reg         tbl_done = 1'b1;
    reg  [4:0]  tbl_count = 5'd0;
    wire [4:0]  tbl_addr;
    reg [127:0] rows [0:15];
    reg  [2:0]  tids [0:15];
    reg  [4:0]  rows_n = 5'd0;
    wire [127:0] tbl_rdata;
    wire [2:0]   tbl_tid;
    assign tbl_rdata = (tbl_addr < rows_n) ? rows[tbl_addr] : 128'd0;
    assign tbl_tid   = (tbl_addr < rows_n) ? tids[tbl_addr] : 3'd4;   // 75-a2: fss 伴随口模型

    wire [3:0]  image_count, dbg_skip;
    wire        ready, load_error_ev;
    wire [2:0]  bmp_error;
    wire [4:0]  dbg_state;
    wire        load_req_t, load_done_t, bmp_trunc;
    wire        st_start, st_abort, enum_wait, source_done;
    wire [31:0] st_cluster, st_size;
    wire [3:0]  theme_img_found, theme_img_dup;
    wire [1:0]  theme_bank0,theme_bank1,theme_bank2,theme_bank3;
    wire [2:0]  bank_theme0,bank_theme1,bank_theme2,bank_theme3;

    bmp_read #(.N_IMG(4), .CONTROLLED_LOAD(1),.CANONICAL_THEME(1)) dut(
        .clk(clk), .rst(rst), .sd_init_done(1'b1), .next_req(1'b0),
        .ready(ready), .state_code(),
        .image_count(image_count), .image_index(),
        .img_width(), .img_height(),
        .dbg_state(dbg_state), .dbg_skip(dbg_skip),
        .write_req(), .write_req_ack(1'b0),
        .bmp_data_wr_en(), .bmp_data(),
        .reload_req(1'b0), .bmp_error(bmp_error),
        .load_error(load_error_ev), .bmp_trunc(bmp_trunc),
        .load_req_toggle(load_req_t), .load_done_toggle(load_done_t),
        .tbl_done(tbl_done), .tbl_count(tbl_count),
        .tbl_addr(tbl_addr), .tbl_rdata(tbl_rdata), .tbl_tid(tbl_tid),
        .enum_wait(enum_wait),
        .st_start(st_start), .st_cluster(st_cluster),
        .st_size(st_size), .st_abort(st_abort),
        .st_valid(1'b0), .st_byte(8'h00),
        .st_done(1'b0), .st_busy(1'b0),
        .load_select(1'b0), .load_select_index(2'd0),
        .load_abort(1'b0), .source_done(source_done),
        .theme_img_found(theme_img_found), .theme_img_dup(theme_img_dup),
        .theme_bank0(theme_bank0), .theme_bank1(theme_bank1),
        .theme_bank2(theme_bank2), .theme_bank3(theme_bank3),
        .bank_theme0(bank_theme0), .bank_theme1(bank_theme1),
        .bank_theme2(bank_theme2), .bank_theme3(bank_theme3));

    // 640x480 BMP = 921654B(区间+模3 合法); 主题名 "T<d>_I"
    task set_row; input integer i; input [31:0] clus; input integer theme;
        reg [31:0] nm;
        begin
            case (theme)
                0: nm = 32'h54305F49;   // "T0_I"
                1: nm = 32'h54315F49;   // "T1_I"
                2: nm = 32'h54325F49;   // "T2_I"
                3: nm = 32'h54335F49;   // "T3_I"
                default: nm = 32'h41423132;  // 非主题 "AB12"
            endcase
            rows[i] = {32'd921654, clus, 8'h20, 24'h424D50, nm};
            tids[i] = (theme >= 0 && theme <= 3) ? theme : 3'd4;   // fss tid 口径
            if (i >= rows_n) rows_n = i + 1;
        end
    endtask
    task chk; input [255:0] tag; input [31:0] exp, got;
        begin
            if (got !== exp) begin
                errors = errors + 1;
                $display("FAIL %0s: got=%h exp=%h (t=%0t)", tag, got, exp, $time);
            end else begin
                $display("OK   %0s = %h (t=%0t)", tag, got, exp, $time);
            end
        end
    endtask
    task clear_rows;
        integer i;
        begin
            for (i = 0; i < 16; i = i + 1) rows[i] = 128'd0;
            rows_n = 0;
        end
    endtask
    task run_enum; input integer wait_lim;
        integer w;
        begin
            w = 0;
            // dbg_state = state: 0=等表 2=表扫描 7=IDLE(枚举完停靠)
            while ((dbg_state != 5'd7) && w < wait_lim) begin @(posedge clk); w = w + 1; end
            repeat (4) @(posedge clk);
        end
    endtask

    initial begin
        rst = 1;
        repeat (4) @(posedge clk);
        rst = 0;
        repeat (4) @(posedge clk);

        // ---- B1: 乱序齐备(目录序 T3,T0,T2,T1) ----
        clear_rows();
        set_row(0, 32'd10, 3);
        set_row(1, 32'd11, 0);
        set_row(2, 32'd12, 2);
        set_row(3, 32'd13, 1);
        tbl_count = 4;
        run_enum(2000);
        chk("B1 image_count", 32'd4, {28'd0, image_count});
        chk("B1 found", 32'hF, {28'd0, theme_img_found});
        chk("B1 theme_bank0", 32'd0, {30'd0, theme_bank0});
        chk("B1 theme_bank1", 32'd1, {30'd0, theme_bank1});
        chk("B1 theme_bank2", 32'd2, {30'd0, theme_bank2});
        chk("B1 theme_bank3", 32'd3, {30'd0, theme_bank3});
        chk("B1 bank_theme0", 32'd0, {29'd0, bank_theme0});
        chk("B1 bank_theme1", 32'd1, {29'd0, bank_theme1});
        chk("B1 bank_theme2", 32'd2, {29'd0, bank_theme2});
        chk("B1 bank_theme3", 32'd3, {29'd0, bank_theme3});
        chk("B1 dup", 32'd0, {28'd0, theme_img_dup});

        // ---- B2: 缺 T2 ----
        clear_rows();
        set_row(0, 32'd10, 0);
        set_row(1, 32'd11, 1);
        set_row(2, 32'd13, 3);
        tbl_count = 3;
        rst = 1; repeat (2) @(posedge clk); rst = 0;   // rows first, then reset(防竞态扫旧行)
        run_enum(2000);
        chk("B2 found", 32'hB, {28'd0, theme_img_found});
        chk("B2 bank_theme2", 32'd4, {29'd0, bank_theme2});   // T3 落 tid3 槽, tid2 槽空=4

        // ---- B3: 重复 T1 ----
        clear_rows();
        set_row(0, 32'd10, 0);
        set_row(1, 32'd14, 1);   // T1 第二件
        set_row(2, 32'd11, 1);   // T1 首件在后
        tbl_count = 3;
        rst = 1; repeat (2) @(posedge clk); rst = 0;
        run_enum(2000);
        chk("B3 dup1", 32'h2, {28'd0, theme_img_dup});
        chk("B3 theme_bank1", 32'd1, {30'd0, theme_bank1});   // 首件槽位

        chk("B3 duplicate preserves first payload",32'd14,dut.image_cluster1);
        // ---- B4: 非主题 BMP 不产生绑定记录 ----
        clear_rows();
        set_row(0, 32'd10, 0);
        set_row(1, 32'd11, 1);
        set_row(2, 32'd15, -1);  // 非主题(走 default 名, 排在主题图后避免与主题槽覆写混淆)
        tbl_count = 3;
        rst = 1; repeat (2) @(posedge clk); rst = 0;
        run_enum(2000);
        chk("B4 image_count", 32'd2, {28'd0, image_count});
        chk("B4 found", 32'h3, {28'd0, theme_img_found});
        chk("B4 bank_theme2", 32'd4, {29'd0, bank_theme2});   // 槽2=非主题, 无绑定记录
        chk("B4 theme_bank0", 32'd0, {30'd0, theme_bank0});
        chk("B4 theme_bank1", 32'd1, {30'd0, theme_bank1});

        chk("B4 mixed preserves theme0 payload",32'd10,dut.image_cluster0);
        chk("B4 mixed preserves theme1 payload",32'd11,dut.image_cluster1);
        if (errors == 0) $display("TEST_PASS tb_theme_bmp all_checks");
        else             $display("TEST_FAIL tb_theme_bmp errors=%0d", errors);
        $finish;
    end
endmodule
