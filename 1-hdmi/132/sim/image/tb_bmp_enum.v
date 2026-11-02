`timescale 1ns/1ps
// tb_bmp_enum.v -- 62-A2 ENUM2: enumeration interval-filter boundary cases.
// Drives bmp_read's fss mock table with 8 rows hitting every boundary of the
// new interval predicate (p=(size-54)/3 divisible, size in [360054, 3139641]):
//   r0 921654   IN  (legacy class A)
//   r1 360053   OUT (1 byte below floor)
//   r2 360054   IN  (exact floor  = 54+3*400*300)
//   r3 921655   OUT (not divisible by 3)
//   r4 3139641  IN  (exact ceiling = 54+3*1023*1023)
//   r5 3139644  OUT (above ceiling, divisible)
//   r6 1440054  IN  (legacy class B)
//   r7 dir-attr OUT (attr filter still applies on top of the interval)
// Expect image_count == 4. The first auto-load is never serviced
// (st_busy tied 1 => start held); the TB finishes right after the count
// assertion, long before the 4 s watchdog.
module tb_bmp_enum;
    reg clk = 0;
    reg rst = 1;
    always #10 clk = ~clk;      // 50 MHz SD domain

    reg sd_init_done = 0;
    reg next_req = 0;
    reg reload_req = 0;
    wire ready;
    wire [3:0] state_code, image_count, image_index;
    wire [2:0] bmp_error;
    reg  write_req_ack = 0;
    wire write_req;
    wire bmp_wr;
    wire [23:0] bmp_rgb;
    wire [15:0] img_width, img_height;
    wire bmp_trunc;
    wire load_req_toggle, load_done_toggle;
    wire [4:0] dbg_state;
    wire [3:0] dbg_skip;

    // fss table mock: 8 boundary rows {size, clus, attr, ext, name}
    reg tbl_done_r = 1'b1;
    reg [4:0] tbl_count_r = 5'd8;
    wire [4:0] tbl_addr;
    reg [127:0] tbl_rdata_r;
    always @(*) case (tbl_addr)
        5'd0: tbl_rdata_r = {32'd921654,  32'h10, 8'h20, 24'h424D50, 32'h494D4730};
        5'd1: tbl_rdata_r = {32'd360053,  32'h11, 8'h20, 24'h424D50, 32'h494D4731};
        5'd2: tbl_rdata_r = {32'd360054,  32'h12, 8'h20, 24'h424D50, 32'h494D4732};
        5'd3: tbl_rdata_r = {32'd921655,  32'h13, 8'h20, 24'h424D50, 32'h494D4733};
        5'd4: tbl_rdata_r = {32'd3139641, 32'h14, 8'h20, 24'h424D50, 32'h494D4734};
        5'd5: tbl_rdata_r = {32'd3139644, 32'h15, 8'h20, 24'h424D50, 32'h494D4735};
        5'd6: tbl_rdata_r = {32'd1440054, 32'h16, 8'h20, 24'h424D50, 32'h494D4736};
        5'd7: tbl_rdata_r = {32'd921654,  32'h17, 8'h10, 24'h424D50, 32'h494D4737}; // dir
        default: tbl_rdata_r = 128'd0;
    endcase

    // streamer mock: never accepts (st_busy=1) -> auto-load start stays held
    wire st_start, st_abort;
    wire [31:0] st_cluster, st_size;

    bmp_read dut (
        .clk(clk), .rst(rst), .sd_init_done(sd_init_done), .next_req(next_req),
        .ready(ready), .state_code(state_code),
        .image_count(image_count), .image_index(image_index),
        .img_width(img_width), .img_height(img_height),
        .write_req(write_req), .write_req_ack(write_req_ack),
        .bmp_data_wr_en(bmp_wr), .bmp_data(bmp_rgb),
        .bmp_error(bmp_error), .load_error(), .bmp_trunc(bmp_trunc),
        .reload_req(reload_req),
        .load_req_toggle(load_req_toggle), .load_done_toggle(load_done_toggle),
        .dbg_state(dbg_state), .dbg_skip(dbg_skip),
        .tbl_done(tbl_done_r), .tbl_count(tbl_count_r),
        .tbl_addr(tbl_addr), .tbl_rdata(tbl_rdata_r),
        .tbl_tid(3'd4),
        .enum_wait(),
        .st_start(st_start), .st_cluster(st_cluster),
        .st_size(st_size), .st_abort(st_abort),
        .st_valid(1'b0), .st_byte(8'h00),
        .st_done(1'b0), .st_busy(1'b1)
    );

    integer errors = 0;
    integer waited = 0;
    initial begin
        rst = 1;
        repeat (4) @(posedge clk);
        rst = 0;
        sd_init_done = 1;      // level, stays high (low = re-init reset ring)
        // wait for enumeration to finish (count stable at 4)
        while ((image_count !== 4'd4) && (waited < 20000)) begin
            @(posedge clk);
            waited = waited + 1;
        end
        repeat (50) @(posedge clk);   // stability window (no late increments)
        if (image_count === 4'd4)
            $display("OK  enum2 interval boundaries: image_count=4 (r0/r2/r4/r6 in, r1/r3/r5/r7 out)");
        else begin
            errors = errors + 1;
            $display("TB-ENUM2 FAIL: image_count=%0d exp=4 (waited=%0d)", image_count, waited);
        end
        if(dut.image_size0 !== 32'd921654 || dut.image_size1 !== 32'd360054 ||
           dut.image_size2 !== 32'd3139641 || dut.image_size3 !== 32'd1440054) begin
            errors=errors+1;
            $display("FAIL stored BMP sizes changed");
        end
        if (errors == 0) $display("TEST_PASS tb_bmp_enum all_checks");
        else             $display("TEST_FAIL tb_bmp_enum errors=%0d", errors);
        $finish;
    end

    initial begin
        #1000000;   // 1 ms watchdog
        $display("TB-ENUM2 TIMEOUT image_count=%0d dbg=%0d", image_count, dbg_state);
        $finish;
    end
endmodule
