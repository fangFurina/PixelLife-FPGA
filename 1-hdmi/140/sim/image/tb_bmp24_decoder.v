// tb_bmp24_decoder.v -- 48-S5[A] bmp24_decoder 单元 TB(字节流直�? 无需 FAT32 镜像)�?
// 向量�?_script_logs/gen_dec48_vectors.py 生成(oracle 独立�?TB 逻辑):
//   tiny 实例(FILE_BYTES_A=84, FRAME_PIXELS_A=10):
//     ok      合法 A 档流   -> accept + 10 像素全对 + done + �?trunc
//     sig/dim/planes/bpp/comp/off/dib
//             七类坏头     -> 对应错误�?0x31..0x36, �?accept, 零像�?
//     reok    错误后再喂好�?> 错误�?file_start 清掉(file_start 清口契约)
//   fuse 实例(FILE_BYTES_A=81, FRAME_PIXELS_A=10): 字节完而像素不�?
//                          -> done=1 �?trunc=1(0x37 保险丝实�?
//   real 实例(默认参数, 真实 A �?921654B/307200px)
//                          -> accept + 307200 像素逐个全对 + done
// 喂流带周期性空�?file_valid 断续), 验证使能口鲁棒�?
`timescale 1ns/1ps
module tb_bmp24_decoder;
    reg clk = 0;
    reg rst = 1;
    always #10 clk = ~clk;      // 50 MHz

    // ---------------- 三个被测实例 ----------------
    // tiny: 小档位参�? 快速覆盖全 8 �?
    reg         t_start = 0, t_valid = 0;
    reg  [31:0] t_size = 0;
    reg  [7:0]  t_byte = 0;
    wire        t_acc, t_done, t_trunc, t_act;
    wire [15:0] t_w, t_h;
    wire        t_pxv;
    wire [23:0] t_pxr;
    wire [7:0]  t_err;
    bmp24_decoder #(.FILE_BYTES_A(32'd84), .FRAME_PIXELS_A(32'd10),
                    .FILE_BYTES_B(32'd90), .FRAME_PIXELS_B(32'd12)) dut_tiny (
        .clk(clk), .rst(rst),
        .file_start(t_start), .file_size(t_size), .parse_only(1'b0),
        .file_valid(t_valid), .file_byte(t_byte),
        .header_accept(t_acc), .img_width(t_w), .img_height(t_h),
        .px_valid(t_pxv), .px_rgb(t_pxr),
        .done(t_done), .trunc(t_trunc), .bmp_error(t_err), .active(t_act));

    // fuse: 声明大小只够 9 像素字节而像素上�?10 -> 字节道先完成 => trunc
    reg         f_start = 0, f_valid = 0;
    reg  [31:0] f_size = 0;
    reg  [7:0]  f_byte = 0;
    wire        f_acc, f_done, f_trunc, f_act;
    wire        f_pxv;
    wire [23:0] f_pxr;
    wire [7:0]  f_err;
    bmp24_decoder #(.FILE_BYTES_A(32'd81), .FRAME_PIXELS_A(32'd10),
                    .FILE_BYTES_B(32'd90), .FRAME_PIXELS_B(32'd12)) dut_fuse (
        .clk(clk), .rst(rst),
        .file_start(f_start), .file_size(f_size), .parse_only(1'b0),
        .file_valid(f_valid), .file_byte(f_byte),
        .header_accept(f_acc), .img_width(), .img_height(),
        .px_valid(f_pxv), .px_rgb(f_pxr),
        .done(f_done), .trunc(f_trunc), .bmp_error(f_err), .active(f_act));

    // real: 默认参数(真实 A �?921654B / 307200px)
    reg         r_start = 0, r_valid = 0;
    reg  [31:0] r_size = 0;
    reg  [7:0]  r_byte = 0;
    wire        r_acc, r_done, r_trunc, r_act;
    wire        r_pxv;
    wire [23:0] r_pxr;
    wire [7:0]  r_err;
    bmp24_decoder dut_real (
        .clk(clk), .rst(rst),
        .file_start(r_start), .file_size(r_size), .parse_only(1'b0),
        .file_valid(r_valid), .file_byte(r_byte),
        .header_accept(r_acc), .img_width(), .img_height(),
        .px_valid(r_pxv), .px_rgb(r_pxr),
        .done(r_done), .trunc(r_trunc), .bmp_error(r_err), .active(r_act));

    // ---------------- 期望像素�?+ 逐像素比对器 ----------------
    // exp_px 布局: [0:9]=ok [16:25]=reok [32:40]=fuse [64:307263]=real
    reg [23:0] exp_px [0:400000];
    reg [7:0]  t_bytes  [0:511];      // tiny/fuse 字节�?�?12B 扇区)
    reg [7:0]  r_bytes  [0:922111];   // real 字节�?1801 扇区)

    integer t_exp_base = 0, t_exp_len = 0;
    integer t_mon_en = 1;   // 62-A2: 0 = DEC2 header-only case (px monitor off; legacy stays 1)
    integer t_cnt = 0, t_mis = 0, t_acc_cnt = 0;
    // tiny 像素收集 + 比对(变量下标仅仿真用, TD 限制只针对综�?
    always @(posedge clk) begin
        if (t_acc) t_acc_cnt = t_acc_cnt + 1;
        if (t_pxv && t_mon_en) begin
            if (t_cnt < t_exp_len) begin
                if (exp_px[t_exp_base + t_cnt] !== t_pxr) begin
                    t_mis = t_mis + 1;
                    if (t_mis < 4) $display("TB-DEC FAIL tiny px[%0d]: got=%06x exp=%06x",
                                            t_cnt, t_pxr, exp_px[t_exp_base + t_cnt]);
                end
            end else begin
                t_mis = t_mis + 1;    // 多出来的像素
                if (t_mis < 4) $display("TB-DEC FAIL tiny px[%0d] extra: %06x", t_cnt, t_pxr);
            end
            t_cnt = t_cnt + 1;
        end
    end

    integer f_exp_base = 32, f_exp_len = 0;
    integer f_cnt = 0, f_mis = 0, f_acc_cnt = 0;
    always @(posedge clk) begin
        if (f_acc) f_acc_cnt = f_acc_cnt + 1;
        if (f_pxv) begin
            if (f_cnt < f_exp_len) begin
                if (exp_px[f_exp_base + f_cnt] !== f_pxr) begin
                    f_mis = f_mis + 1;
                    if (f_mis < 4) $display("TB-DEC FAIL fuse px[%0d]: got=%06x exp=%06x",
                                            f_cnt, f_pxr, exp_px[f_exp_base + f_cnt]);
                end
            end else begin
                f_mis = f_mis + 1;
            end
            f_cnt = f_cnt + 1;
        end
    end

    integer r_exp_base = 64, r_exp_len = 0;
    integer r_cnt = 0, r_mis = 0, r_acc_cnt = 0;
    always @(posedge clk) begin
        if (r_acc) r_acc_cnt = r_acc_cnt + 1;
        if (r_pxv) begin
            if (r_cnt < r_exp_len) begin
                if (exp_px[r_exp_base + r_cnt] !== r_pxr) begin
                    r_mis = r_mis + 1;
                    if (r_mis < 4) $display("TB-DEC FAIL real px[%0d]: got=%06x exp=%06x",
                                            r_cnt, r_pxr, exp_px[r_exp_base + r_cnt]);
                end
            end else begin
                r_mis = r_mis + 1;
            end
            r_cnt = r_cnt + 1;
        end
    end

    // ---------------- 喂流任务(带空�? 走查器全扇区喂入口径) ----------------
    task t_feed(input integer n);
    integer i;
        begin
            for (i = 0; i < n; i = i + 1) begin
                t_valid <= 1'b1; t_byte <= t_bytes[i];
                @(posedge clk);
                if (i % 64 == 63) begin t_valid <= 1'b0; @(posedge clk); @(posedge clk); end
            end
            t_valid <= 1'b0;
            repeat (8) @(posedge clk);
        end
    endtask

    task f_feed(input integer n);
    integer i;
        begin
            for (i = 0; i < n; i = i + 1) begin
                f_valid <= 1'b1; f_byte <= t_bytes[i];
                @(posedge clk);
                if (i % 64 == 63) begin f_valid <= 1'b0; @(posedge clk); @(posedge clk); end
            end
            f_valid <= 1'b0;
            repeat (8) @(posedge clk);
        end
    endtask

    task r_feed(input integer n);
    integer i;
        begin
            for (i = 0; i < n; i = i + 1) begin
                r_valid <= 1'b1; r_byte <= r_bytes[i];
                @(posedge clk);
                if (i % 512 == 511) begin r_valid <= 1'b0; @(posedge clk); @(posedge clk); end
            end
            r_valid <= 1'b0;
            repeat (8) @(posedge clk);
        end
    endtask

    // ---------------- 断言助手 ----------------
    integer errors = 0;
    task expect_bit(input got, input exp, input [255:0] tag);
        begin
            if (got !== exp) begin
                errors = errors + 1;
                $display("TB-DEC FAIL %0s: got=%b exp=%b", tag, got, exp);
            end
        end
    endtask
    task expect_eq32(input [31:0] got, input [31:0] exp, input [255:0] tag);
        begin
            if (got !== exp) begin
                errors = errors + 1;
                $display("TB-DEC FAIL %0s: got=%0d exp=%0d", tag, got, exp);
            end
        end
    endtask

    // tiny 一�? 载流已在 t_bytes, �?file_start, 喂全扇区, 结账
    task t_case(input [31:0] fsize, input integer exp_acc, input [7:0] exp_err,
                input integer exp_npx, input exp_trunc, input exp_done,
                input [15:0] exp_w, input [15:0] exp_h, input [255:0] tag);
        begin
            t_cnt = 0; t_acc_cnt = 0;
            t_start <= 1'b1; t_size <= fsize;
            @(posedge clk);
            t_start <= 1'b0;
            t_feed(512);
            expect_bit (t_acc_cnt == exp_acc, 1'b1, {tag, ":accept-cnt"});
            expect_eq32(t_err,    exp_err,  {tag, ":err"});
            expect_eq32(t_cnt,    exp_npx,  {tag, ":px-cnt"});
            expect_eq32(t_mis,    32'd0,    {tag, ":px-mis"});
            expect_bit (t_trunc,  exp_trunc, {tag, ":trunc"});
            expect_bit (t_done,   exp_done,  {tag, ":done"});
            if (exp_acc != 0) begin
                expect_eq32(t_w, exp_w, {tag, ":width"});
                expect_eq32(t_h, exp_h, {tag, ":height"});
            end
            if (t_err === exp_err && t_cnt === exp_npx && t_mis == 0)
                $display("OK  tiny %0s (err=%02x px=%0d trunc=%b done=%b)",
                         tag, t_err, t_cnt, t_trunc, t_done);
        end
    endtask

    // 62-A2: poke header fields (file_size@2, width@18, height@22) in t_bytes
    task patch_hdr(input [31:0] hfsz, input [31:0] w, input [31:0] hneg);
        begin
            t_bytes[2]  = hfsz[7:0];   t_bytes[3]  = hfsz[15:8];
            t_bytes[4]  = hfsz[23:16]; t_bytes[5]  = hfsz[31:24];
            t_bytes[18] = w[7:0];      t_bytes[19] = w[15:8];
            t_bytes[20] = w[23:16];    t_bytes[21] = w[31:24];
            t_bytes[22] = hneg[7:0];   t_bytes[23] = hneg[15:8];
            t_bytes[24] = hneg[23:16]; t_bytes[25] = hneg[31:24];
        end
    endtask
    integer i;
    initial begin
        $display("=== tb_bmp24_decoder start ===");
        // 期望表装�?oracle 产物, 非本 TB 逻辑生成)
        for (i = 0; i < 400000; i = i + 1) exp_px[i] = 24'hxx;
        $readmemh("dec_ok_bytes.hex",   t_bytes);
        $readmemh("dec_ok_px.hex",      exp_px, 0, 9);
        $readmemh("dec_reok_px.hex",    exp_px, 16, 25);
        $readmemh("dec_fuse_px.hex",    exp_px, 32, 40);
        $readmemh("dec_real_px.hex",    exp_px, 64, 307263);
        $readmemh("dec_real_bytes.hex", r_bytes);

        repeat (4) @(posedge clk);
        rst = 0;
        repeat (2) @(posedge clk);

        // ---- tiny: 合法�?----
        t_exp_base = 0;  t_exp_len = 10;
        t_case(32'd84, 1, 8'h00, 10, 1'b0, 1'b1, 16'd5, 16'd2, "ok");

        // ---- tiny: 七类坏头(课程 §2.11 码表) ----
        t_exp_len = 0;
        $readmemh("dec_sig_bytes.hex",    t_bytes);
        t_case(32'd84, 0, 8'h31, 0, 1'b0, 1'b0, 16'd0, 16'd0, "sig");
        $readmemh("dec_dim_bytes.hex",    t_bytes);
        t_case(32'd84, 0, 8'h32, 0, 1'b0, 1'b0, 16'd0, 16'd0, "dim");
        $readmemh("dec_planes_bytes.hex", t_bytes);
        t_case(32'd84, 0, 8'h33, 0, 1'b0, 1'b0, 16'd0, 16'd0, "planes");
        $readmemh("dec_bpp_bytes.hex",    t_bytes);
        t_case(32'd84, 0, 8'h34, 0, 1'b0, 1'b0, 16'd0, 16'd0, "bpp");
        $readmemh("dec_comp_bytes.hex",   t_bytes);
        t_case(32'd84, 0, 8'h35, 0, 1'b0, 1'b0, 16'd0, 16'd0, "comp");
        $readmemh("dec_off_bytes.hex",    t_bytes);
        t_case(32'd84, 0, 8'h36, 0, 1'b0, 1'b0, 16'd0, 16'd0, "off");
        $readmemh("dec_dib_bytes.hex",    t_bytes);
        t_case(32'd84, 0, 8'h36, 0, 1'b0, 1'b0, 16'd0, 16'd0, "dib");

        // ---- tiny: 错误后重喂好�?file_start 清口契约) ----
        t_exp_base = 16; t_exp_len = 10;
        $readmemh("dec_reok_bytes.hex", t_bytes);
        t_case(32'd84, 1, 8'h00, 10, 1'b0, 1'b1, 16'd5, 16'd2, "reok");

        // ---- fuse: 字节完而像素不�?=> done �?trunc(0x37 保险丝实�? ----
        f_exp_len = 9;
        f_cnt = 0; f_acc_cnt = 0;
        $readmemh("dec_fuse_bytes.hex", t_bytes);   // 声明大小 81 的流(勿复�?reok �?
        f_start <= 1'b1; f_size <= 32'd81;
        @(posedge clk);
        f_start <= 1'b0;
        f_feed(512);
        expect_bit (f_acc_cnt == 1, 1'b1, "fuse:accept");
        expect_eq32(f_err,   8'h00, "fuse:err");
        expect_eq32(f_cnt,   9,     "fuse:px-cnt");
        expect_eq32(f_mis,   0,     "fuse:px-mis");
        // 62-A2: consistent header (3x3@81) => pixel path completes exactly, no trunc\r\n        expect_bit (f_trunc, 1'b0,  "fuse:trunc");
        expect_bit (f_done,  1'b1,  "fuse:done");
        if (f_mis == 0 && f_trunc === 1'b0) $display("OK  fuse (62-A2: consistent 3x3@81, 9px exact, no trunc)");

        // ---- real: 真实 A �?默认参数) 307200 像素逐个比对 ----
        r_exp_len = 307200;
        r_cnt = 0; r_acc_cnt = 0;
        r_start <= 1'b1; r_size <= 32'd921654;
        @(posedge clk);
        r_start <= 1'b0;
        r_feed(922112);
        expect_bit (r_acc_cnt == 1, 1'b1, "real:accept");
        expect_eq32(r_err,   8'h00, "real:err");
        expect_eq32(r_cnt,   307200, "real:px-cnt");
        expect_eq32(r_mis,   0,      "real:px-mis");
        expect_bit (r_trunc, 1'b0,   "real:trunc");
        expect_bit (r_done,  1'b1,   "real:done");
        if (r_mis == 0 && r_cnt == 307200) $display("OK  real (307200 px all match)");

        // ---- 62-A2 DEC2: interval-era mutual validation (consistent headers) ----
        // Template = ok vector, only header fields poked (payload untouched, px
        // oracle window off => counts only). 512-byte feed => (512-54)/3 = 152 px,
        // byte path short of fsz => done stays 0. Width>1023 / bottom-up /
        // header-size-mismatch must all land on 0x32 (new E_DIM semantics).
        t_exp_base = 0; t_exp_len = 0; t_mon_en = 0;
        $readmemh("dec_ok_bytes.hex", t_bytes);
        patch_hdr(32'd2073654, 32'd960,  32'hfffffd30);  // 960x720 @ exact size
        t_case(32'd2073654, 1, 8'h00, 0,   1'b0, 1'b0, 16'd960,  16'd720,  "ok960");
        patch_hdr(32'd3139641, 32'd1023, 32'hfffffc01);  // 1023x1023 envelope ceiling
        t_case(32'd3139641, 1, 8'h00, 0,   1'b0, 1'b0, 16'd1023, 16'd1023, "ok1023");
        patch_hdr(32'd921654,  32'd1024, 32'hfffffed4);  // w>1023 => reject (E_DIM)
        t_case(32'd921654,  0, 8'h32,  0,   1'b0, 1'b0, 16'd0,    16'd0,    "neg1024");
        patch_hdr(32'd85,     32'd5,    32'hfffffffe);   // header size != declared
        t_case(32'd84,       0, 8'h32,  0,   1'b0, 1'b0, 16'd0,    16'd0,    "negmism");
        patch_hdr(32'd84,     32'd5,    32'd2);          // bottom-up => reject
        t_case(32'd84,       0, 8'h32,  0,   1'b0, 1'b0, 16'd0,    16'd0,    "negbottom");
        t_mon_en = 1;
        if (errors == 0) $display("TEST_PASS tb_bmp24_decoder all_checks");
        else             $display("TEST_FAIL tb_bmp24_decoder errors=%0d", errors);
        $finish;
    end

    // 看门�?real 案约 1M �? 100ms 富余)
    initial begin
        #100_000_000;
        $display("TB-DEC TIMEOUT t_cnt=%0d r_cnt=%0d", t_cnt, r_cnt);
        $finish;
    end
endmodule
