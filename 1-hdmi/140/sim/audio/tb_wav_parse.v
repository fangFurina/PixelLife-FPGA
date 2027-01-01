`timescale 1ns/1ps
/*********************************************************************
 * tb_wav_parse.v -- P5a Step3 wav_parse 定稿门 TB (方案卡: 合法/采样率不对/
 * 位深不对/截断 四类用例 + ffmpeg LIST 镜像/奇块填充/零长块/窗口耗尽 边界)
 * data_off 语义 = data 块 payload(PCM) 起始字节偏移(非块头位置)。
 * 用例 2 逐字节镜像 OUT48 实测文件头: fmt(16) + LIST(INFO/ISFT,26B) -> 块头@70, payload@78。
 *********************************************************************/
`timescale 1ns/1ps
module tb_wav_parse;
    reg clk = 0, rst = 1;
    always #10 clk = ~clk;      // 50 MHz

    reg         byte_en = 0;
    reg  [7:0]  byte_data = 0;
    reg         window_end = 0;
    wire        done, ok;
    wire [15:0] data_off;

    wav_parse dut(.clk(clk),.rst(rst),.byte_en(byte_en),.byte_data(byte_data),
                  .window_end(window_end),.done(done),.ok(ok),.data_off(data_off));

    reg [7:0] mem [0:2047];
    integer errors = 0;

    // done 为 1 拍脉冲 -> 粘性捕获供断言
    reg done_seen = 0, seen_ok = 0;
    reg [15:0] seen_off = 16'hFFFF;
    always @(posedge clk) begin
        if(rst) begin done_seen<=0; end
        else if(done) begin done_seen<=1; seen_ok<=ok; seen_off<=data_off; end
    end

    // ---- feed mem[0..n-1]; window_end 在喂完后拉高一拍再撤 ----
    task feed;
        input integer n;
        input integer we;            // 1 = 喂完拉 window_end (截断用例)
        integer i;
        begin
            @(posedge clk); window_end <= 1'b0;
            for(i=0;i<n;i=i+1) begin
                @(posedge clk);
                byte_data <= mem[i];
                byte_en   <= 1'b1;
            end
            @(posedge clk); byte_en <= 1'b0;
            if(we) begin @(posedge clk); window_end <= 1'b1; @(posedge clk); window_end <= 1'b0; end
            repeat(6) @(posedge clk);
        end
    endtask

    task expect4;
        input        eok;
        input [15:0] eoff;
        input [255:0] tag;
        begin
            if(done_seen!==1'b1) begin errors=errors+1; $display("FAIL %0s: no done pulse", tag); end
            else if(seen_ok!==eok) begin errors=errors+1; $display("FAIL %0s: ok=%b exp=%b", tag, seen_ok, eok); end
            else if(eok && seen_off!==eoff)
                                 begin errors=errors+1; $display("FAIL %0s: off=%0d exp=%0d", tag, seen_off, eoff); end
            else                 $display("PASS %0s (ok=%b off=%0d)", tag, seen_ok, seen_off);
        end
    endtask

    task dorst;
        begin
            rst = 1; repeat(3) @(posedge clk); rst = 0; repeat(2) @(posedge clk);
            done_seen = 0;
        end
    endtask

    // ---- 头部构造助手 ----
    task put4(input integer o, input [31:0] v);
        begin mem[o]=v[7:0]; mem[o+1]=v[15:8]; mem[o+2]=v[23:16]; mem[o+3]=v[31:24]; end
    endtask
    task riff_head(input integer o);   // "RIFF"+size 占位+​"WAVE"
        begin
            mem[o]=8'h52; mem[o+1]=8'h49; mem[o+2]=8'h46; mem[o+3]=8'h46;
            put4(o+4, 32'h0000_0000);
            mem[o+8]=8'h57; mem[o+9]=8'h41; mem[o+10]=8'h56; mem[o+11]=8'h45;
        end
    endtask
    task fmt_chunk(input integer o, input [31:0] rate, input [15:0] tag,
                   input [15:0] ch, input [15:0] bits, input [31:0] csz);
        integer k;
        begin
            mem[o]=8'h66; mem[o+1]=8'h6d; mem[o+2]=8'h74; mem[o+3]=8'h20; // "fmt "
            put4(o+4, csz);
            put4(o+8,   {16'h0000, tag});
            put4(o+10,  {16'h0000, ch});
            put4(o+12,  rate);
            put4(o+16,  32'd192000);      // 平均码率(不校验)
            put4(o+20,  {16'h0000, 16'd4}); // 对齐(不校验)
            put4(o+22,  {16'h0000, bits});
            if(csz>32'd18) for(k=18;k<csz;k=k+1) mem[o+8+k]=8'h00;
        end
    endtask
    task data_chunk(input integer o);
        begin
            mem[o]=8'h64; mem[o+1]=8'h61; mem[o+2]=8'h74; mem[o+3]=8'h61; // "data"
            put4(o+4, 32'h00010000);
        end
    endtask

    integer i;
    initial begin
        // ---- 用例1: 合法 PCM, data@44 ----
        riff_head(0); fmt_chunk(12, 32'd48000, 16'd1, 16'd2, 16'd16, 32'd16);
        data_chunk(36);
        dorst; feed(44, 0); expect4(1, 16'd44, "case1-legal44");

        // ---- 用例2: ffmpeg 镜像 (fmt16 + LIST/INFO 26B -> data 块头@70, payload@78) ----
        riff_head(0); fmt_chunk(12, 32'd48000, 16'd1, 16'd2, 16'd16, 32'd16);
        mem[36]=8'h4c; mem[37]=8'h49; mem[38]=8'h53; mem[39]=8'h54;      // "LIST"
        put4(40, 32'd26);
        mem[44]=8'h49; mem[45]=8'h4e; mem[46]=8'h46; mem[47]=8'h4f;      // "INFO"
        mem[48]=8'h49; mem[49]=8'h53; mem[50]=8'h46; mem[51]=8'h54;      // "ISFT"
        put4(52, 32'd13);
        for(i=56;i<70;i=i+1) mem[i]=8'h41;                                // 13+1 对齐余量填充
        data_chunk(70);
        dorst; feed(86, 0); expect4(1, 16'd78, "case2-ffmpeg-list");

        // ---- 用例3: 采样率 44100 -> 不合法 ----
        riff_head(0); fmt_chunk(12, 32'd44100, 16'd1, 16'd2, 16'd16, 32'd16);
        data_chunk(36);
        dorst; feed(44, 0); expect4(0, 16'hFFFF, "case3-rate44100");

        // ---- 用例4: 位深 8bit -> 不合法 ----
        riff_head(0); fmt_chunk(12, 32'd48000, 16'd1, 16'd2, 16'd8, 32'd16);
        data_chunk(36);
        dorst; feed(44, 0); expect4(0, 16'hFFFF, "case4-bits8");

        // ---- 用例5: 截断 (fmt 后 data 块头只给一半, window_end) ----
        riff_head(0); fmt_chunk(12, 32'd48000, 16'd1, 16'd2, 16'd16, 32'd16);
        mem[36]=8'h64; mem[37]=8'h61; mem[38]=8'h74; mem[39]=8'h61;
        dorst; feed(38, 1); expect4(0, 16'hFFFF, "case5-truncated");

        // ---- 用例6: fmt_tag=3 (float) -> 不合法 ----
        riff_head(0); fmt_chunk(12, 32'd48000, 16'd3, 16'd2, 16'd16, 32'd16);
        data_chunk(36);
        dorst; feed(44, 0); expect4(0, 16'hFFFF, "case6-float-tag");

        // ---- 用例7: 奇数块填充 (JUNK csz=5 -> data payload@58) ----
        riff_head(0); fmt_chunk(12, 32'd48000, 16'd1, 16'd2, 16'd16, 32'd16);
        mem[36]=8'h4a; mem[37]=8'h55; mem[38]=8'h4e; mem[39]=8'h4b;      // "JUNK"
        put4(40, 32'd5);
        for(i=44;i<50;i=i+1) mem[i]=8'h5a;                                // 5 载荷 + 1 填充
        data_chunk(50);
        dorst; feed(66, 0); expect4(1, 16'd58, "case7-odd-chunk-pad");

        // ---- 用例8: 非法 RIFF ("RIFX") -> 不合法 ----
        riff_head(0); mem[3]=8'h58;
        fmt_chunk(12, 32'd48000, 16'd1, 16'd2, 16'd16, 32'd16);
        data_chunk(36);
        dorst; feed(44, 0); expect4(0, 16'hFFFF, "case8-bad-riff");

        // ---- 用例9: data 先于 fmt -> 不合法 ----
        riff_head(0); data_chunk(12);
        fmt_chunk(20, 32'd48000, 16'd1, 16'd2, 16'd16, 32'd16);
        dorst; feed(28, 0); expect4(0, 16'hFFFF, "case9-data-first");

        // ---- 用例10: fmt csz=18 (cbSize) -> data payload@46 ----
        riff_head(0); fmt_chunk(12, 32'd48000, 16'd1, 16'd2, 16'd16, 32'd18);
        data_chunk(38);
        dorst; feed(54, 0); expect4(1, 16'd46, "case10-fmt18");

        // ---- 用例11: 窗口耗尽 (超大 JUNK 块, idx 达 1024) ----
        riff_head(0);
        mem[12]=8'h4a; mem[13]=8'h55; mem[14]=8'h4e; mem[15]=8'h4b;
        put4(16, 32'd100000);
        for(i=20;i<1200;i=i+1) mem[i]=8'h00;
        dorst; feed(1200, 0); expect4(0, 16'hFFFF, "case11-window-cap");

        // ---- 用例12: 零长块后接 data ----
        riff_head(0);
        mem[12]=8'h4a; mem[13]=8'h55; mem[14]=8'h4e; mem[15]=8'h4b;
        put4(16, 32'd0);
        fmt_chunk(20, 32'd48000, 16'd1, 16'd2, 16'd16, 32'd16);
        data_chunk(44);
        dorst; feed(60, 0); expect4(1, 16'd52, "case12-zero-chunk");

        if(errors==0) $display("TB_WAV_PARSE ALL PASS");
        else          $display("TB_WAV_PARSE FAILED errors=%0d", errors);
        $finish;
    end

    initial begin
        #5_000_000;
        $display("TB_WAV_PARSE TIMEOUT");
        $finish;
    end
endmodule
