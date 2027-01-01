`timescale 1ns/1ps
/*********************************************************************
 * tb_fss_dirloop.v -- 54-A6-S0: fat32_volume_scanner 根目录簇链环防护 TB
 *
 * 卡镜像 fat32_img_dirloop.hex(同 tb_bmp_dirloop): FAT[2]=2 自环 + 全 0xE5 目录。
 * fss 的 S_DIR/S_FAT 无限乒乓 => tbl_done 永不升起、scan_busy 永高; 且环链
 * 读数不断 => 五重收口之 3(无读数型看门狗)永不触发 —— 本 TB 验证新收口 5。
 *
 * DUT 以 DIR_CHAIN_MAX=8 例化(板上默认 1024): 7 次推进后收口。
 *
 * 断言:
 *   1) tbl_done 升起且 mnt_err==5(ERR_CHAIN, 54-A6-S0 新码);
 *   2) mnt_ok 仍为 1(挂载本身成功, 走查被守卫截断 ≠ BPB 失败);
 *   3) dir_steps 恰为 7;
 *   4) scan_busy 落回 0; tbl_count==0(0xE5 不进表)。
 *********************************************************************/
module tb_fss_dirloop;
    reg clk = 0, rst = 1;
    always #10 clk = ~clk;      // 50 MHz

    // ---- 合成环簇卡镜像 ----
    reg [7:0] mem [0:21504];
    initial $readmemh("fat32_img_dirloop.hex", mem);

    // ---- mock SD 读响应: 1 字节/拍 ----
    reg tb_valid = 0, tb_end = 0;
    reg [7:0] tb_byte = 0;
    reg busy_r = 0;
    reg [31:0] cur;
    integer bi = 0;

    // ---- DUT 信号 ----
    wire scan_busy, scan_sd_read;
    wire [31:0] scan_sd_addr;
    wire [31:0] mnt_data_lba, mnt_fat_lba, mnt_root_clus;
    wire [2:0]  mnt_spc_shift;
    wire [3:0]  mnt_state;
    wire mnt_ok;
    wire [7:0] mnt_err;
    wire tbl_done;
    wire [4:0] tbl_count, lfn_cnt;
    wire [127:0] tbl_rdata;

    fat32_volume_scanner #(
        .SCAN_EN       (1),
        .N_ENT         (16),
        .WD_CLKS       (100_000_000),
        .DIR_CHAIN_MAX (8)          // TB 缩小加速(板上默认 1024)
    ) dut (
        .clk(clk), .rst(rst),
        .start(1'b1),               // 电平触发, 收口后驻 S_DONE
        .sd_init_done(1'b1),
        .scan_busy(scan_busy),
        .scan_sd_read(scan_sd_read), .scan_sd_addr(scan_sd_addr),
        .sd_sec_read_data(tb_byte), .sd_sec_read_data_valid(tb_valid),
        .sd_sec_read_end(tb_end),
        .mnt_data_lba(mnt_data_lba), .mnt_fat_lba(mnt_fat_lba),
        .mnt_root_clus(mnt_root_clus), .mnt_spc_shift(mnt_spc_shift),
        .mnt_state(mnt_state), .mnt_ok(mnt_ok), .mnt_err(mnt_err),
        .tbl_done(tbl_done), .tbl_count(tbl_count),
        .tbl_addr(5'd0), .tbl_rdata(tbl_rdata), .lfn_cnt(lfn_cnt)
    );

    always @(posedge clk or posedge rst) begin
        if(rst) begin
            busy_r <= 0; tb_valid <= 0; tb_end <= 0; bi <= 0;
        end else begin
            tb_valid <= 0; tb_end <= 0;
            if(!busy_r) begin
                if(scan_sd_read) begin busy_r <= 1; cur <= scan_sd_addr; bi <= 0; end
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

    integer errors = 0;
    integer t;
    initial begin
        rst = 1; repeat(6) @(posedge clk); rst = 0;
        t = 0;
        while(tbl_done == 1'b0 && t < 10) begin #1_000_000; t = t + 1; end
        if(tbl_done !== 1'b1) begin
            $display("FAIL tbl-never-done state=%0d dir_steps=%0d busy=%0d", dut.state, dut.dir_steps, scan_busy);
            errors = errors + 1;
        end else begin
            $display("NOTE tbl done ~%0dms dir_steps=%0d mnt_err=%0d mnt_ok=%0d", t, dut.dir_steps, mnt_err, mnt_ok);
            if(mnt_err !== 8'd5) begin
                $display("FAIL mnt-err got=%0d exp=5 (ERR_CHAIN)", mnt_err);
                errors = errors + 1;
            end
            if(mnt_ok !== 1'b1) begin
                $display("FAIL mnt-ok got=%0d exp=1 (mount itself succeeded)", mnt_ok);
                errors = errors + 1;
            end
            if(dut.dir_steps !== 10'd7) begin
                $display("FAIL dir-steps got=%0d exp=7", dut.dir_steps);
                errors = errors + 1;
            end
        end
        if(tbl_count !== 5'd0) begin
            $display("FAIL tbl-count got=%0d exp=0 (all-0xE5 dir)", tbl_count);
            errors = errors + 1;
        end
        if(scan_busy !== 1'b0) begin
            $display("FAIL scan-busy still 1 after closure");
            errors = errors + 1;
        end
        if(errors == 0) $display("TB_FSS_DIRLOOP ALL PASS");
        else            $display("TB_FSS_DIRLOOP FAILED errors=%0d", errors);
        $finish;
    end

    initial begin
        #50_000_000;
        $display("TB_FSS_DIRLOOP TIMEOUT state=%0d dir_steps=%0d busy=%0d", dut.state, dut.dir_steps, scan_busy);
        $finish;
    end
endmodule
