`timescale 1ns/1ps
/*********************************************************************
 * tb_wav_dirloop.v -- 54-A6-S0: wav_scan 根目录簇链环防护 TB
 *
 * 卡镜像 fat32_img_dirloop.hex(同 tb_bmp_dirloop): FAT[2]=2 自环 + 全 0xE5 目录。
 * 环卡上 wav_scan 的 S_DIR_RD/S_FAT_RD/S_FAT_APPLY 无限乒乓, scan_busy 永高
 * = SD 读总线被独占锁死(全系统停摆) —— 本 TB 验证步数守卫把这条死路收口。
 *
 * BPB 参数直接常量喂入(与镜像一致): data_lba=34, fat_lba=32, root=2, spc_shift=3。
 * DUT 以 DIR_CHAIN_MAX=8 例化(板上默认 1024): 7 次推进后按"链尾"收口进头扫描。
 *
 * 断言:
 *   1) scan_done 收口升起且 scan_guard==1(新观测口);
 *   2) dir_steps 恰为 7;
 *   3) wav_count==0(0xE5=已删除, 不收集);
 *   4) scan_busy 落回 0(总线释放 = 环防护的关键收益)。
 *********************************************************************/
module tb_wav_dirloop;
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
    wire [2:0] wav_count;
    wire [31:0] t_base0, t_base1, t_base2, t_base3;
    wire [31:0] t_words0, t_words1, t_words2, t_words3;
    wire [8:0]  t_skip0, t_skip1, t_skip2, t_skip3;
    wire scan_done, scan_guard;

    wav_scan #(
        .DIR_CHAIN_MAX (10'd8)      // TB 缩小加速(板上默认 1024)
    ) dut (
        .clk(clk), .rst(rst),
        .start(1'b1),               // 电平触发, 收口后驻 S_DONE
        .sd_init_done(1'b1),
        .scan_busy(scan_busy),
        .scan_sd_read(scan_sd_read), .scan_sd_addr(scan_sd_addr),
        .sd_sec_read_data(tb_byte), .sd_sec_read_data_valid(tb_valid),
        .sd_sec_read_end(tb_end),
        .bpb_data_lba(32'd34), .bpb_fat_lba(32'd32),
        .bpb_root_clus(32'd2), .bpb_spc_shift(3'd3),
        .wav_count(wav_count),
        .t_base0(t_base0), .t_base1(t_base1), .t_base2(t_base2), .t_base3(t_base3),
        .t_words0(t_words0), .t_words1(t_words1), .t_words2(t_words2), .t_words3(t_words3),
        .t_skip0(t_skip0), .t_skip1(t_skip1), .t_skip2(t_skip2), .t_skip3(t_skip3),
        .scan_done(scan_done),
        .scan_guard(scan_guard)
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
        while(scan_done == 1'b0 && t < 10) begin #1_000_000; t = t + 1; end
        if(scan_done !== 1'b1) begin
            $display("FAIL scan-never-done state=%0d dir_steps=%0d busy=%0d", dut.state, dut.dir_steps, scan_busy);
            errors = errors + 1;
        end else begin
            $display("NOTE scan done ~%0dms dir_steps=%0d guard=%0d wav_count=%0d", t, dut.dir_steps, scan_guard, wav_count);
            if(scan_guard !== 1'b1) begin
                $display("FAIL scan-guard got=%0d exp=1", scan_guard);
                errors = errors + 1;
            end
            if(dut.dir_steps !== 10'd7) begin
                $display("FAIL dir-steps got=%0d exp=7", dut.dir_steps);
                errors = errors + 1;
            end
        end
        if(wav_count !== 3'd0) begin
            $display("FAIL wav-count got=%0d exp=0 (all-0xE5 dir)", wav_count);
            errors = errors + 1;
        end
        if(scan_busy !== 1'b0) begin
            $display("FAIL scan-busy still 1 after closure (bus locked!)");
            errors = errors + 1;
        end
        if(errors == 0) $display("TB_WAV_DIRLOOP ALL PASS");
        else            $display("TB_WAV_DIRLOOP FAILED errors=%0d", errors);
        $finish;
    end

    initial begin
        #50_000_000;
        $display("TB_WAV_DIRLOOP TIMEOUT state=%0d dir_steps=%0d busy=%0d", dut.state, dut.dir_steps, scan_busy);
        $finish;
    end
endmodule
