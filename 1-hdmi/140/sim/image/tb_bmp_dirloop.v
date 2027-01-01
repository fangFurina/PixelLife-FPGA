`timescale 1ns/1ps
/*********************************************************************
 * tb_bmp_dirloop.v -- 54-A6-S2: fss + bmp_read 环卡集成 TB(自 S0 版重自)
 *
 * 卡镜像 fat32_img_dirloop.hex(FAT[2]=2 自环 + 全 0xE5 目录):
 *   S0 版 bmp_read 自带目录走查, 守卫在 bmp 侧收口(state_code 0xc);
 *   S2 起 bmp_read 不再走目录链(吃 fss 条目表), 环防护由 fss 侧独担 ——
 *   本 TB 验证两件套的集成闭环:
 *     1) fss 走查被步数守卫截断(mnt_err=5, tbl_done=1, tbl_count=0);
 *     2) bmp_read 等到"空表"(tbl_done=1 且 count=0) -> ST_ERROR + state_code=0xb
 *        (与旧空目录枚举失败同口径), 且不发起任何 SD 读(等表态无读动作)。
 * fss 以 DIR_CHAIN_MAX=8 例化(板上默认 1024, TB 缩小加速)。
 *********************************************************************/
module tb_bmp_dirloop;
    reg clk = 0, rst = 1;
    always #10 clk = ~clk;      // 50 MHz

    // ---- 合成环簇卡镜像 ----
    reg [7:0] mem [0:21504];
    initial $readmemh("fat32_img_dirloop.hex", mem);

    // ---- mock SD 读响应: 1 字节/拍(响应线两 DUT 广播共享) ----
    reg tb_valid = 0, tb_end = 0;
    reg [7:0] tb_byte = 0;
    reg busy_r = 0;
    reg [31:0] cur;
    integer bi = 0;

    wire sd_init_done = 1'b1;

    // ---- fss(被测 1): 挂载成功 + 目录走查被环守卫截断 ----
    wire fss_busy, fss_sd_read, fss_tbl_done;
    wire [31:0] fss_sd_addr;
    wire [31:0] mnt_data_lba, mnt_fat_lba, mnt_root_clus;
    wire [2:0]  mnt_spc_shift;
    wire [7:0]   mnt_spc;
    wire mnt_ok; wire [7:0] mnt_err;
    wire [4:0] tbl_count;
    wire [4:0] tbl_addr;
    wire [127:0] tbl_rdata;

    fat32_volume_scanner #(
        .SCAN_EN       (1),
        .N_ENT         (16),
        .WD_CLKS       (100_000_000),
        .DIR_CHAIN_MAX (8)          // TB 缩小加速(板上默认 1024)
    ) u_fss (
        .clk(clk), .rst(rst),
        .start(1'b1),               // 电平触发(等价仲裁器首扫放行后保持)
        .sd_init_done(sd_init_done),
        .scan_busy(fss_busy),
        .scan_sd_read(fss_sd_read), .scan_sd_addr(fss_sd_addr),
        .sd_sec_read_data(tb_byte), .sd_sec_read_data_valid(tb_valid),
        .sd_sec_read_end(tb_end),
        .mnt_data_lba(mnt_data_lba), .mnt_fat_lba(mnt_fat_lba),
        .mnt_root_clus(mnt_root_clus), .mnt_spc_shift(mnt_spc_shift),
        .mnt_spc(mnt_spc), .mnt_state(), .mnt_ok(mnt_ok), .mnt_err(mnt_err),
        .tbl_done(fss_tbl_done), .tbl_count(tbl_count),
        .tbl_addr(tbl_addr), .tbl_rdata(tbl_rdata),
        .lfn_cnt()
    );

    // ---- bmp_read(被测 2): 吃表枚举, 空表 -> ST_ERROR/0xb ----
    reg  next_req = 1'b0;
    reg  reload_req = 1'b0;
    reg  write_req_ack = 1'b0;
    wire ready;
    wire [3:0] state_code, image_count, image_index;
    wire [15:0] img_width, img_height;
    wire write_req;
    wire bmp_data_wr_en; wire [23:0] bmp_data;
    // 59-S5: bmp_read 数据遍移交 streamer —— 本 TB 空表路径永不启流, st_* 悬空接
    wire st_start, st_abort, st_done, st_busy;
    wire [31:0] st_cluster, st_size;
    wire [2:0] bmp_error; wire load_error, bmp_trunc;
    wire load_req_toggle, load_done_toggle;
    wire [4:0] dbg_state; wire [3:0] dbg_skip;
    wire enum_wait;

    // mock 读多路: fss/bmp 都可能请求, 响应按"当前被服务者"地址回 —— 本卡
    // 流程里 bmp 永不发起读(空表即错), 只需响应 fss; mock 以 fss 请求为准。
    wire sd_sec_read = fss_sd_read;
    wire [31:0] sd_sec_read_addr = fss_sd_addr;

    bmp_read #(.N_IMG(4'd8)) dut (
        .clk(clk), .rst(rst), .sd_init_done(sd_init_done), .next_req(next_req),
        .ready(ready), .state_code(state_code),
        .image_count(image_count), .image_index(image_index),
        .img_width(img_width), .img_height(img_height),
        .write_req(write_req), .write_req_ack(write_req_ack),
        .bmp_data_wr_en(bmp_data_wr_en), .bmp_data(bmp_data),
        .bmp_error(bmp_error), .load_error(load_error), .reload_req(reload_req),
        .bmp_trunc(bmp_trunc),
        .load_req_toggle(load_req_toggle), .load_done_toggle(load_done_toggle),
        .dbg_state(dbg_state), .dbg_skip(dbg_skip),
        .tbl_done(fss_tbl_done), .tbl_count(tbl_count),
        .tbl_addr(tbl_addr), .tbl_rdata(tbl_rdata),
        .tbl_tid(3'd4),   // 101-a2-05: tid port now steers theme slots; tie to non-theme
        .enum_wait(enum_wait),
        .st_start(st_start), .st_cluster(st_cluster),
        .st_size(st_size), .st_abort(st_abort),
        .st_valid(1'b0), .st_byte(8'h00),
        .st_done(st_done), .st_busy(st_busy)
    );

    always @(posedge clk or posedge rst) begin
        if(rst) begin
            busy_r <= 0; tb_valid <= 0; tb_end <= 0; bi <= 0;
        end else begin
            tb_valid <= 0; tb_end <= 0;
            if(!busy_r) begin
                if(sd_sec_read) begin busy_r <= 1; cur <= sd_sec_read_addr; bi <= 0; end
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

    // 观测: bmp 的 0xb 命中 + bmp 自身读请求数(应恒 0)
    integer errb_hits = 0;
    integer bmp_reads = 0;
    always @(posedge clk) begin
        if(!rst) begin
            if(state_code == 4'hb) errb_hits <= errb_hits + 1;
            if(st_start)           bmp_reads  <= bmp_reads + 1;   // 59-S5: 观测口改启流脉冲(空表路径应恒 0)
        end
    end

    integer errors = 0;
    integer t;
    initial begin
        rst = 1; repeat(6) @(posedge clk); rst = 0;
        t = 0;
        while((fss_tbl_done !== 1'b1) && t < 10) begin #1_000_000; t = t + 1; end
        if(fss_tbl_done !== 1'b1) begin
            $display("FAIL fss-never-closed state=%0d dir_steps=%0d", u_fss.state, u_fss.dir_steps);
            errors = errors + 1;
        end else begin
            $display("NOTE fss closed ~%0dms mnt_err=%0d mnt_ok=%0d tbl_count=%0d dir_steps=%0d",
                     t, mnt_err, mnt_ok, tbl_count, u_fss.dir_steps);
            if(mnt_err !== 8'd5) begin $display("FAIL mnt-err got=%0d exp=5 (ERR_CHAIN)", mnt_err); errors = errors + 1; end
            if(mnt_ok !== 1'b1)  begin $display("FAIL mnt-ok got=%0d exp=1", mnt_ok); errors = errors + 1; end
        end
        // bmp: 空表 -> 0xb(空目录枚举失败口径), 无读动作, image_count=0
        t = 0;
        while(errb_hits == 0 && t < 5) begin #1_000_000; t = t + 1; end
        if(errb_hits == 0) begin
            $display("FAIL bmp-never-errored state=%0d code=%0h enum_wait=%0d", dbg_state, state_code, enum_wait);
            errors = errors + 1;
        end else $display("NOTE bmp hit 0xb (empty-table enum failure), bmp_reads=%0d", bmp_reads);
        if(image_count !== 4'd0) begin $display("FAIL image-count got=%0d exp=0", image_count); errors = errors + 1; end
        if(bmp_reads !== 0)     begin $display("FAIL bmp issued %0d read cycles (enum must be read-free)", bmp_reads); errors = errors + 1; end

        if(errors == 0) $display("TB_BMP_DIRLOOP ALL PASS");
        else            $display("TB_BMP_DIRLOOP FAILED errors=%0d", errors);
        $finish;
    end

    initial begin
        #50_000_000;
        $display("TB_BMP_DIRLOOP TIMEOUT fss_state=%0d bmp_state=%0d code=%0h", u_fss.state, dbg_state, state_code);
        $finish;
    end
endmodule
