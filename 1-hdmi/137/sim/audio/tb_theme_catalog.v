`timescale 1ns/1ps
/*********************************************************************
 * tb_theme_catalog.v -- 75-a2 主题音频索引 TB(wav_scan 寄宿解析)
 *
 * 被检链 = tb_wav_scan_streamer 同款最小栈(wav_scan -> streamer -> svc ->
 * mock SD), 表口由 TB 直接供表。验证规划 §九"先验证索引":
 *   C1 四主题齐备  : T0..T3_M 全部头校验通过 -> theme_audio_valid=F,
 *                    theme_slot0..3=0/1/2/3, dup=0
 *   C2 缺 T1       : 主题行只放 T0/T2/T3 -> valid=1101(b2=0)
 *   C3 重复 T0     : 两件 T0_M(都合法) -> dup[0]=1, slot0=首件槽位
 *   C4 T2 头坏     : T2_M 用 44.1kHz(校验必败) -> valid[2]=0(不绑定)
 *   C5 非主题在前  : 无主题 WAV 占槽 0 -> T0/T1 绑到槽 1/2(绑定=校验槽,
 *                    不是枚举槽)
 * 判据: !== 抓 X; FAIL 计数 + TEST_PASS/TEST_FAIL。
 *********************************************************************/
module tb_theme_catalog #(parameter MAX_TRACKS=4);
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

    localparam [31:0] DATA_LBA = 32'd100;
    localparam [31:0] FAT_LBA  = 32'd32;
    reg  [2:0]  spc_sh = 3'd3;

    reg         sd_init_done = 1'b0;
    reg         start = 1'b0;
    wire        ws_busy, ws_done;
    wire        ws_start2, ws_abort2, fs_valid2, fs_done2, fs_busy2, str_req2;
    wire [31:0] ws_clus2, ws_size2, str_lba2;
    wire [7:0]  fs_byte2;
    wire        svc_valid2, svc_done2, svc_busy2;
    wire [7:0]  svc_byte2, svc_err2;
    wire [8:0]  svc_bidx2;
    reg        sd_valid = 0;
    reg [7:0]  sd_byte = 8'h00;
    reg        end_q = 0;
    reg        stall_arm = 0;
    integer    stall_wait = 0;
    reg [9:0]  bi_r = 0;
    reg        busy = 0;
    reg [31:0] cur = 0;
    reg [31:0] cur_lba;
    integer    clust_sect = 8;
    wire       sd_end = end_q || (bi_r == 10'd512);
    wire [2:0]  wav_count;
    wire [31:0] t_base0,t_base1,t_base2,t_base3;
    wire [31:0] t_words0,t_words1,t_words2,t_words3;
    wire [8:0]  t_skip0,t_skip1,t_skip2,t_skip3;
    wire [3:0]  theme_audio_valid, theme_dup;
    wire [1:0]  theme_slot0,theme_slot1,theme_slot2,theme_slot3;

    wav_scan #(.MAX_TRACKS(MAX_TRACKS)) u_ws(
        .clk(clk), .rst(rst), .start(start), .sd_init_done(sd_init_done),
        .scan_busy(ws_busy),
        .bpb_data_lba(DATA_LBA), .bpb_spc_shift(spc_sh),
        .ws_start(ws_start2), .ws_cluster(ws_clus2),
        .ws_size(ws_size2), .ws_abort(ws_abort2),
        .fs_valid(fs_valid2), .fs_byte(fs_byte2),
        .fs_done(fs_done2), .fs_busy(fs_busy2),
        .tbl_done(tbl_done), .tbl_count(tbl_count),
        .tbl_addr(tbl_addr), .tbl_rdata(tbl_rdata), .tbl_tid(tbl_tid),
        .wav_count(wav_count),
        .t_base0(t_base0), .t_base1(t_base1), .t_base2(t_base2), .t_base3(t_base3),
        .t_words0(t_words0), .t_words1(t_words1), .t_words2(t_words2), .t_words3(t_words3),
        .t_skip0(t_skip0), .t_skip1(t_skip1), .t_skip2(t_skip2), .t_skip3(t_skip3),
        .theme_audio_valid(theme_audio_valid), .theme_dup(theme_dup),
        .theme_slot0(theme_slot0), .theme_slot1(theme_slot1),
        .theme_slot2(theme_slot2), .theme_slot3(theme_slot3),
        .scan_done(ws_done));

    fat32_file_streamer u_str(
        .clk(clk), .rst(rst),
        .file_start(ws_start2), .first_cluster(ws_clus2),
        .file_size(ws_size2), .file_abort(ws_abort2),
        .spc_shift(spc_sh), .fat_lba(FAT_LBA), .data_lba(DATA_LBA),
        .sector_busy(svc_busy2), .sector_req(str_req2), .sector_lba(str_lba2),
        .sector_valid(svc_valid2), .sector_byte(svc_byte2), .sector_done(svc_done2),
        .sector_byte_index(svc_bidx2), .sector_error(svc_err2),
        .file_busy(fs_busy2), .file_done(fs_done2), .file_valid(fs_valid2),
        .file_byte(fs_byte2), .file_byte_offset(), .fs_error());

    wire        bus_read = ws_busy ? str_req2 : 1'b0;
    wire [31:0] bus_addr = ws_busy ? str_lba2 : 32'd0;
    wire        drv_read;
    wire [31:0] drv_addr;
    sd_sector_service #(.WD_LIMIT(27'd2000)) u_svc(
        .clk(clk), .rst(rst),
        .arb_req(bus_read), .arb_addr(bus_addr),
        .sd_sec_read(drv_read), .sd_sec_read_addr(drv_addr),
        .sd_init_done(sd_init_done),
        .sd_sec_read_data_valid(sd_valid), .sd_sec_read_data(sd_byte),
        .sd_sec_read_end(sd_end),
        .sector_valid(svc_valid2), .sector_byte(svc_byte2), .sector_done(svc_done2),
        .sector_byte_index(svc_bidx2), .sector_busy(svc_busy2),
        .sector_error(svc_err2));

    reg  [7:0] mem [0:262143];
    always @(posedge clk or posedge rst) begin
        if (rst || !sd_init_done) begin
            busy <= 0; sd_valid <= 0; bi_r <= 0; end_q <= 0; stall_wait <= 0;
        end else begin
            sd_valid <= 0;
            end_q    <= 0;
            if (!busy) begin
                if (drv_read && !stall_arm) begin
                    busy <= 1; cur <= drv_addr; bi_r <= 0;
                end
            end else if (bi_r < 512) begin
                sd_byte  <= mem[cur*32'd512 + bi_r];
                sd_valid <= 1;
                bi_r     <= bi_r + 1;
            end else begin
                busy <= 0; bi_r <= 0;
            end
        end
    end

    // ---- WAV 头生成(tb_wav_scan_streamer 同款) ----
    integer hb_off;
    task hb_byte; input [7:0] b;
        begin
            mem[cur_lba*512 + hb_off] = b;
            hb_off = hb_off + 1;
        end
    endtask
    task hb_str; input [31:0] s;
        integer i;
        begin
            for (i = 0; i < 4; i = i + 1) hb_byte(s >> (8*(3-i)));
        end
    endtask
    task hb_w16; input [15:0] v;
        begin
            hb_byte(v[7:0]); hb_byte(v[15:8]);
        end
    endtask
    task hb_w32; input [31:0] v;
        begin
            hb_byte(v[7:0]); hb_byte(v[15:8]); hb_byte(v[23:16]); hb_byte(v[31:24]);
        end
    endtask
    task build_wav; input [31:0] c; input rate_ok;
        integer i;
        reg [31:0] riff_sz;
        begin
            cur_lba = DATA_LBA + (c - 2)*clust_sect;
            hb_off = 0;
            riff_sz = 36 + 100;
            hb_str("RIFF"); hb_w32(riff_sz); hb_str("WAVE");
            hb_str("fmt "); hb_w32(32'd16);
            hb_w16(16'd1);
            hb_w16(16'd2);
            hb_w32(rate_ok ? 32'd48000 : 32'd44100);
            hb_w32(32'd192000);
            hb_w16(16'd4);
            hb_w16(16'd16);
            hb_str("data"); hb_w32(32'd100);
            for (i = 0; i < 64; i = i + 1) hb_byte((i*11 + 7) & 255);
        end
    endtask
    task fat_wr; input [31:0] c; input [31:0] v;
        begin
            mem[FAT_LBA*512 + c*4 + 0] = v[7:0];
            mem[FAT_LBA*512 + c*4 + 1] = v[15:8];
            mem[FAT_LBA*512 + c*4 + 2] = v[23:16];
            mem[FAT_LBA*512 + c*4 + 3] = v[31:24];
        end
    endtask
    // 行写: theme<0 = 无主题名
    task set_row; input integer i; input [31:0] clus; input [31:0] size;
                   input integer theme; input rate_ok;
        reg [31:0] nm;
        begin
            case (theme)
                0: nm = 32'h54305F4D;   // "T0_M"
                1: nm = 32'h54315F4D;   // "T1_M"
                2: nm = 32'h54325F4D;   // "T2_M"
                3: nm = 32'h54335F4D;   // "T3_M"
                default: nm = 32'h415AAAA1;  // 非主题
            endcase
            rows[i] = {size, clus, 8'h20, 24'h574156, nm};
            tids[i] = (theme >= 0 && theme <= 3) ? theme : 3'd4;   // fss tid 口径
            if (i >= rows_n) rows_n = i + 1;
            if (theme >= 0 || theme == -1) build_wav(clus, rate_ok);
            fat_wr(clus, 32'h0FFFFFF8);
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
    task init_reset;
        begin
            sd_init_done = 0;
            repeat (6) @(posedge clk);
            sd_init_done = 1;
            repeat (4) @(posedge clk);
        end
    endtask
    task run_scan; input integer wait_lim;
        integer w;
        begin
            @(posedge clk); start = 1;
            w = 0;
            while (!ws_done && w < wait_lim) begin @(posedge clk); w = w + 1; end
            @(posedge clk); start = 0;
            chk("scan-done", 32'd1, {31'd0, ws_done});
        end
    endtask
    task clear_rows;
        integer i;
        begin
            for (i = 0; i < 16; i = i + 1) rows[i] = 128'd0;
            rows_n = 0;
        end
    endtask

    initial begin
        rst = 1;
        repeat (4) @(posedge clk);
        rst = 0;
        init_reset();

        if(MAX_TRACKS==3)begin
            clear_rows();
            set_row(0,32'd12,32'd200,2,1);
            set_row(1,32'd10,32'd200,0,1);
            set_row(2,32'd11,32'd200,1,1);
            set_row(3,32'd13,32'd200,3,1);
            tbl_count=4;run_scan(60000);
            chk("3 count",3,wav_count);chk("3 themes",7,theme_audio_valid);
            chk("3 slot0",1,theme_slot0);chk("3 slot1",2,theme_slot1);chk("3 slot2",0,theme_slot2);
            chk("3 base0",DATA_LBA+80,t_base0);chk("3 base1",DATA_LBA+64,t_base1);
            chk("3 base2",DATA_LBA+72,t_base2);chk("3 unused base",0,t_base3);
            chk("3 words",39,t_words0);chk("3 unused words",0,t_words3);chk("3 unused skip",0,t_skip3);
            init_reset();clear_rows();
            set_row(0,32'd10,32'd200,0,1);set_row(1,32'd12,32'd200,2,1);
            tbl_count=2;run_scan(60000);
            chk("3 missing count",2,wav_count);chk("3 missing themes",5,theme_audio_valid);
            init_reset();clear_rows();
            set_row(0,32'd10,32'd200,0,1);set_row(1,32'd11,32'd200,1,0);
            set_row(2,32'd12,32'd200,2,1);tbl_count=3;run_scan(60000);
            chk("3 bad header count",2,wav_count);chk("3 bad header themes",5,theme_audio_valid);
            chk("3 compressed slot2",1,theme_slot2);
            if(errors)$fatal(1,"three WAV catalog failed");
            $display("THREE_WAV_CATALOG errors=0");$finish;
        end

        // ---- C1: 四主题齐备 ----
        clear_rows();
        set_row(0, 32'd10, 32'd200, 0, 1);
        set_row(1, 32'd11, 32'd200, 1, 1);
        set_row(2, 32'd12, 32'd200, 2, 1);
        set_row(3, 32'd13, 32'd200, 3, 1);
        tbl_count = 4;
        run_scan(60000);
        chk("C1 audio_valid", 32'hF, {28'd0, theme_audio_valid});
        chk("C1 slot0", 32'd0, {30'd0, theme_slot0});
        chk("C1 slot1", 32'd1, {30'd0, theme_slot1});
        chk("C1 slot2", 32'd2, {30'd0, theme_slot2});
        chk("C1 slot3", 32'd3, {30'd0, theme_slot3});
        chk("C1 dup", 32'd0, {28'd0, theme_dup});

        // ---- C2: 缺 T1 ----
        init_reset();
        clear_rows();
        set_row(0, 32'd10, 32'd200, 0, 1);
        set_row(1, 32'd12, 32'd200, 2, 1);
        set_row(2, 32'd13, 32'd200, 3, 1);
        tbl_count = 3;
        run_scan(60000);
        chk("C2 audio_valid", 32'hD, {28'd0, theme_audio_valid});
        chk("C2 slot2", 32'd1, {30'd0, theme_slot2});
        chk("C2 slot3", 32'd2, {30'd0, theme_slot3});

        // ---- C3: 重复 T0(两件都合法) ----
        init_reset();
        clear_rows();
        set_row(0, 32'd10, 32'd200, 0, 1);
        set_row(1, 32'd14, 32'd200, 0, 1);   // 第二件 T0
        set_row(2, 32'd11, 32'd200, 1, 1);
        tbl_count = 3;
        run_scan(60000);
        chk("C3 dup0", 32'h1, {28'd0, theme_dup});
        chk("C3 slot0-first", 32'd0, {30'd0, theme_slot0});
        chk("C3 audio_valid", 32'h3, {28'd0, theme_audio_valid});

        // ---- C4: T2 头坏(44.1kHz 校验必败) ----
        init_reset();
        clear_rows();
        set_row(0, 32'd10, 32'd200, 0, 1);
        set_row(1, 32'd12, 32'd200, 2, 0);   // T2 坏头
        set_row(2, 32'd13, 32'd200, 3, 1);
        tbl_count = 3;
        run_scan(60000);
        chk("C4 audio_valid", 32'h9, {28'd0, theme_audio_valid});
        chk("C4 slot3", 32'd1, {30'd0, theme_slot3});

        // ---- C5: 非主题 WAV 占首槽 ----
        init_reset();
        clear_rows();
        set_row(0, 32'd15, 32'd200, -1, 1);  // 无主题名行(theme=-1 走非主题名)
        set_row(1, 32'd10, 32'd200, 0, 1);
        set_row(2, 32'd11, 32'd200, 1, 1);
        tbl_count = 3;
        run_scan(60000);
        chk("C5 slot0", 32'd1, {30'd0, theme_slot0});
        chk("C5 slot1", 32'd2, {30'd0, theme_slot1});
        chk("C5 audio_valid", 32'h3, {28'd0, theme_audio_valid});

        // ---- C6: 完整主题但目录乱序 T3,T0,T2,T1 ----
        init_reset();
        clear_rows();
        set_row(0, 32'd13, 32'd200, 3, 1);
        set_row(1, 32'd10, 32'd200, 0, 1);
        set_row(2, 32'd12, 32'd200, 2, 1);
        set_row(3, 32'd11, 32'd200, 1, 1);
        tbl_count = 4;
        run_scan(60000);
        chk("C6 audio_valid", 32'hF, {28'd0, theme_audio_valid});
        chk("C6 slot0", 32'd1, {30'd0, theme_slot0});
        chk("C6 slot1", 32'd3, {30'd0, theme_slot1});
        chk("C6 slot2", 32'd2, {30'd0, theme_slot2});
        chk("C6 slot3", 32'd0, {30'd0, theme_slot3});

        if (errors == 0) $display("TEST_PASS tb_theme_catalog all_checks");
        else             $display("TEST_FAIL tb_theme_catalog errors=%0d", errors);
        $finish;
    end
endmodule
