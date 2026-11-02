`timescale 1ns/1ps
/*********************************************************************
 * bmp24_decoder.v -- 48-S5[A] image 层拆分(课程第4课 §2.11 对位, 2026-09-15)
 *
 * 职责: BMP 字节流 -> RGB 像素流 的**纯解码器**。不碰 SD 总线、不知道
 *       FAT/扇区/簇的存在 —— 上游(文件系统层走查器)喂什么字节它收什么。
 *       与旧 bmp_read 内嵌解析的分工: 头解析+校验、BGR->RGB 拼装、
 *       字节/像素计数、完成与截断判定全部在这里; 走查器只管"把哪个
 *       扇区读出来"和"失败后重读/跳过"。
 *
 * 接口契约(image 层, 课程 §2.12):
 *   输入  file_start(1 拍) + file_size(随拍给出或保持) -> 开始新文件;
 *         file_valid/file_byte = 字节流(允许任意拍空隙, 从文件字节 0 起)。
 *   输出  header_accept(1 拍): 第 53 字节判完、九项校验全过(对位旧
 *         ST_HEADER 拍末的 header_ok);
 *         img_width/img_height: 随 header_accept 锁存(供缩放/OSD);
 *         px_valid/px_rgb: 1 拍 1 像素 {R,G,B}(BGR 字节序已换位);
 *         done(电平锁存): 字节达 file_size 或像素达上限(对位旧完成分支);
 *         trunc(电平锁存): 字节完而像素不足(=S2 哨兵, 课程 0x37;
 *                           两档位下算术恒假, 为改档位/加档位的保险丝);
 *         bmp_error[7:0]: 置位保持到下个 file_start, 8 码见下表。
 *
 * 错误码表(课程 §2.11 口径, 码值沿用课程):
 *   0x31 ERR_SIGNATURE  签名不是 "BM"
 *   0x32 ERR_DIMENSIONS file_size/宽/高 与档位 A(640x480)/B(800x600) 不符
 *                       (本工程的 file_size 在枚举层已过滤成两档, 故
 *                        "尺寸不符"含"声明大小与档位互证失败")
 *   0x33 ERR_PLANES     planes != 1
 *   0x34 ERR_BPP        bpp != 24
 *   0x35 ERR_COMPRESSION compression != 0
 *   0x36 ERR_OFFSET     像素数据偏移 != 54 或 DIB 头大小 != 40
 *                       (课程无 DIB 独立码, 按"头布局异常"并入此码)
 *   0x37 ERR_TRUNCATED  文件字节读完而像素不足
 *   0x38 ERR_UPSTREAM   上游(文件系统)错误保留码(解码器自身不发)
 *   判码优先级: 31 > 36 > 33 > 34 > 35 > 32(先查到的结构错优先)。
 *
 * 时序注记(与旧 bmp_read 逐位对齐, S5b 等价性依据):
 *   - 像素拼装门 = (byte_cnt>=54)&&(byte_cnt<file_size)&&(pixel_cnt<pixel_limit),
 *     与旧 ST_FILE 的 (file_byte_count>=54)&&(file_byte_count<file_size)
 *     &&(pixel_count<pixel_limit) 逐字对应;
 *   - done 判定与旧 ST_FILE 拍末 (file_byte_count>=file_size)||
 *     (pixel_count>=pixel_limit) 等价: 走查器整扇区喂入(含文件尾部分
 *     扇区的剩余字节), 扇区结束时采样 done 即为同值;
 *   - 头解析仅在首遍: 旧链路 ST_HEADER 先读首扇区解析、ST_FILE 再从
 *     文件头重读整份文件 —— 新链路走查器在 header_accept 后同样从头
 *     重新喂流(接口不变, 双读首扇区的既有行为保留)。
 *
 * TD 6.2.1 安全写法: 无内存数组/动态下标、无 generate 内函数、纯 V2001。
 * S5a 阶段以"输入恒 0 的货架例化"进 top.v(综合折叠, 报告 SHA 与 S1 全等
 * = 对位流零贡献); S5b 才由 bmp_read 真实驱动。
 *********************************************************************/
module bmp24_decoder #(
  parameter [31:0] FILE_BYTES_A   = 32'd921654,   // A 档: 640x480 top-down 24bit
  parameter [31:0] FRAME_PIXELS_A = 32'd307200,
  parameter [31:0] FILE_BYTES_B   = 32'd1440054,  // B 档: 800x600 top-down 24bit
  parameter [31:0] FRAME_PIXELS_B = 32'd480000
)(
  input  wire        clk, rst,
  input  wire        file_start,      // 1 拍: 开始新文件(清全部状态/错误)
  input  wire [31:0] file_size,       // 声明文件大小(枚举层过滤后的档位值)
  input  wire        parse_only,      // 随 file_start 采样: 本遍只验头不产像素
                                       // (走查器"头校验遍/数据遍"双读契约, 48-S5[B])
  input  wire        file_valid,      // 本拍 file_byte 有效
  input  wire [7:0]  file_byte,
  output reg         header_accept,   // 1 拍: 九项校验全过
  output reg  [15:0] img_width, img_height,   // header_accept 拍锁存
  output reg         px_valid,        // 1 拍 1 像素
  output reg  [23:0] px_rgb,          // {R,G,B}
  output reg         done,            // 电平锁存, file_start 清
  output reg         trunc,           // 电平锁存, file_start 清
  output reg  [7:0]  bmp_error,       // 置位保持, file_start 清
  output wire        active           // file_start 后到 done/错误都在收流
);
  localparam [7:0] E_SIG=8'h31, E_DIM=8'h32, E_PLANES=8'h33, E_BPP=8'h34,
                   E_COMP=8'h35, E_OFF=8'h36, E_TRUNC=8'h37, E_UP=8'h38;
  // 62-A2: 两档常量(WIDTH_A/HEIGHT_TOP_A/B)随白名单判档一并退役;
  // FILE_BYTES_A/B 等参数仅留端口表作实例化兼容(TB 覆写不报错), 逻辑不再使用。

  reg [31:0] fsz;              // file_start 锁存的声明大小
  reg        val_only;         // parse_only 锁存: 校验遍不产像素/不判完成
  reg [31:0] byte_cnt;         // 已收字节数(含 54 字节头)
  // An accepted header has at most 1023*1023 pixels (<2^20).
  // The counter increments only while below the accepted pixel_limit.
  reg [19:0] pixel_cnt;
  reg [1:0]  rgb_phase;        // 0=B 1=G 2=R(拼装拍)
  reg [7:0]  blue_hold, green_hold;
  // ---- 头字段寄存器(与旧 bmp_read 同名同位序) ----
  reg [31:0] hdr_file_size;
  reg [9:0] hdr_width,hdr_height;
  reg width_high_bad,height_high_bad;
  // Constant fields are checked byte-by-byte, retaining all comparisons
  // and their original priority without storing 144 raw field bits.
  reg sig_bad,off_bad,planes_bad,bpp_bad,comp_bad;
  reg declared_size_bad;

  assign active = (byte_cnt != 32'd0) || fsz != 32'd0;

  // ---- 62-A2: pixel_limit = 真头 w*h(header_accept 拍锁存) ----
  // 旧两档选择((fsz==B)?FB:FA)随区间档放开失效; 像素装配在 byte>=54 才发生,
  // 锁存发生在第 53 字节拍, 时序上先于一切消费者。
  reg [19:0] pixel_limit;

  // ---- 九项校验 -> 8 码(在第 53 字节拍组合求值) ----
  // 62-A2: E_DIM(0x32) 语义 = "头与声明大小互证失败"(区间档放开后替代白名单):
  //   ① hdr_file_size == fsz(声明一致)
  //   ② w ∈ [1,1023](1023 = 行缓冲 W_SRC=10 上限; >1023 即拒 ⇒ src_w[9:0]
  //      截断隐患〔卡 §一-A#15〕在结构上不可达)
  //   ③ top-down 负高且 |h| ∈ [1,1023](0xFFFFFC01 = -1023)
  //   ④ 54 + 3wh == fsz(几何互证; 含行填充 BMP 自动被拒 —— 大小对不上)
  // 11x11→10x10: w,h ∈ [1,1023] ⇒ [9:0] 切片精确; >1023 时范围项先真, 乘积项
  // don't-care。10x10 积 < 2^20, TD 单颗 DSP 即容(11x11 会被拆 3 颗)。
  wire [9:0] w_chk    = hdr_width[9:0];
  wire [9:0] h_chk    = (~hdr_height[9:0]) + 10'd1;     // |负高| 低 10 位
  wire [19:0] wh_prod = w_chk * h_chk;
  // w_chk/h_chk are ten bits even for rejected headers, so this complete
  // arithmetic range is bounded. 3*(1023^2)+54 < 2^22. Keep all 32 bits
  // of the original fields/range checks and file-size comparison intact.
  // Width/height complete by byte 25. Reuse pixel_limit at byte 26 and
  // the no-longer-needed declared-size register at byte 27. The public
  // acceptance event remains byte 53, with no extra interface latency.
  wire [21:0] wh3_p54_bounded = {2'd0,pixel_limit} + {1'b0,pixel_limit,1'b0} + 22'd54;
  wire [31:0] wh3_p54 = {10'd0,wh3_p54_bounded};
  wire dim_bad    = declared_size_bad
                 || (hdr_width == 10'd0) || width_high_bad
                 || height_high_bad || (hdr_height == 10'd0)
                 || (hdr_file_size != fsz);
  wire [7:0] head_err = sig_bad    ? E_SIG    :
                        off_bad    ? E_OFF    :
                        planes_bad ? E_PLANES :
                        bpp_bad    ? E_BPP    :
                        comp_bad   ? E_COMP   :
                        dim_bad    ? E_DIM    : 8'h00;
  wire head_last = (byte_cnt == 32'd53);           // 第 54 字节(索引 53)拍

  // ---- 像素拼装门(与旧 ST_FILE 逐字对应) ----
  wire px_gate = (byte_cnt >= 32'd54) && (byte_cnt < fsz) && (pixel_cnt < pixel_limit);

  always @(posedge clk or posedge rst) begin
    if (rst) begin
      fsz<=32'd0; byte_cnt<=32'd0; pixel_cnt<=20'd0; rgb_phase<=2'd0;
      blue_hold<=8'h00; green_hold<=8'h00;
      header_accept<=1'b0; img_width<=16'd640; img_height<=16'd480;
      px_valid<=1'b0; px_rgb<=24'h0; done<=1'b0; trunc<=1'b0; bmp_error<=8'h00;
      val_only<=1'b0;
      hdr_file_size<=0;hdr_width<=0;hdr_height<=0;
      width_high_bad<=0;height_high_bad<=0;
      sig_bad<=0;off_bad<=0;planes_bad<=0;bpp_bad<=0;comp_bad<=0;
      declared_size_bad<=1'b1;
    end else begin
      px_valid <= 1'b0;                     // 像素脉冲只宽 1 拍
      header_accept <= 1'b0;                // 接受脉冲只宽 1 拍
      if (file_start) begin
        fsz <= file_size;
        val_only <= parse_only;
        byte_cnt <= 32'd0; pixel_cnt <= 20'd0; rgb_phase <= 2'd0;
        blue_hold <= 8'h00; green_hold <= 8'h00;
        header_accept <= 1'b0; done <= 1'b0; trunc <= 1'b0; bmp_error <= 8'h00;
        pixel_limit <= 20'd0;                  // true header must precede all pixels
        declared_size_bad<=1'b1;
        sig_bad<=0;off_bad<=0;planes_bad<=0;bpp_bad<=0;comp_bad<=0;
        width_high_bad<=0;height_high_bad<=0;
      end else if (file_valid && !done && (bmp_error == 8'h00)) begin
        // ---- 完成判定·字节道: byte_cnt 已越过声明大小(计数落定后的下一拍)。
        // 正常档位下 done 先由像素道在同一拍置位、本分支被 done 门挡住 ->
        // trunc 恒不置(两档位算术恒假的电路体现); 只有"字节够而像素不足"
        // (改档位/加档位出错)才会走到这里 => 0x37 保险丝。
        // 注意文件尾部分扇区的剩余字节仍会被走查器喂入, 故本分支必达。
        if (byte_cnt >= fsz) begin
          if (!val_only) begin
            done <= 1'b1;
            if (pixel_cnt < pixel_limit) trunc <= 1'b1;
          end
        end else begin
          case (byte_cnt)
            32'd0: if(file_byte!=8'h42)sig_bad<=1;
            32'd1: if(file_byte!=8'h4d)sig_bad<=1;
            32'd2: hdr_file_size[7:0]   <= file_byte;
            32'd3: hdr_file_size[15:8]  <= file_byte;
            32'd4: hdr_file_size[23:16] <= file_byte;
            32'd5: hdr_file_size[31:24] <= file_byte;
            32'd6: declared_size_bad <= (hdr_file_size != fsz);
            32'd10: if(file_byte!=8'd54)off_bad<=1;
            32'd11,32'd12,32'd13: if(file_byte!=0)off_bad<=1;
            32'd14: if(file_byte!=8'd40)off_bad<=1;
            32'd15,32'd16,32'd17: if(file_byte!=0)off_bad<=1;
            32'd18: hdr_width[7:0]   <= file_byte;
            // All 22 upper width bits must be zero. Reduce them as they
            // arrive, rather than discarding them with a ten-bit slice.
            32'd19: begin hdr_width[9:8]<=file_byte[1:0];width_high_bad<=|file_byte[7:2];end
            32'd20,32'd21: if(file_byte!=0)width_high_bad<=1;
            32'd22: hdr_height[7:0]   <= file_byte;
            // Top-down -1023..-1 is exactly: upper 22 bits all one,
            // lower ten bits nonzero. Retain every original range check.
            32'd23: begin hdr_height[9:8]<=file_byte[1:0];height_high_bad<=file_byte[7:2]!=6'h3f;end
            32'd24,32'd25: if(file_byte!=8'hff)height_high_bad<=1;
            32'd26: begin if(file_byte!=8'd1)planes_bad<=1;pixel_limit<=wh_prod;end
            32'd27: begin if(file_byte!=0)planes_bad<=1;hdr_file_size<=wh3_p54;end
            32'd28: if(file_byte!=8'd24)bpp_bad<=1;
            32'd29: if(file_byte!=0)bpp_bad<=1;
            32'd30,32'd31,32'd32,32'd33: if(file_byte!=0)comp_bad<=1;
            default: ;
          endcase
          if (head_last) begin
            // ---- 九项校验判定拍(全部头字段已到齐) ----
            if (head_err != 8'h00) begin
              bmp_error <= head_err;        // 置位保持到下个 file_start
            end else begin
              header_accept <= 1'b1;
              // Header checks above guarantee both dimensions are 1..1023.
              // Expose that proven bound to synthesis; no accepted value changes.
              img_width  <= {6'd0,w_chk};
              img_height <= {6'd0,h_chk};
              // pixel_limit was computed at byte 26; no pixels can be
              // emitted before this successful byte-53 acceptance.
            end
          end else if (byte_cnt >= 32'd54) begin
            // ---- 像素区(只在头通过后到达; 校验遍 val_only 跳过 ->
            //      与旧链路"ST_HEADER 只解析不产像素"逐位对齐, 48-S5[B]) ----
            if (px_gate && !val_only) begin
              case (rgb_phase)
                2'd0: begin blue_hold <= file_byte; rgb_phase <= 2'd1; end
                2'd1: begin green_hold <= file_byte; rgb_phase <= 2'd2; end
                default: begin
                  px_rgb <= {file_byte, green_hold, blue_hold};   // BGR -> RGB
                  px_valid <= 1'b1;
                  rgb_phase <= 2'd0;
                  pixel_cnt <= pixel_cnt + 20'd1;
                  if ((pixel_cnt + 20'd1) >= pixel_limit) done <= 1'b1;
                end
              endcase
            end
          end
        end
        byte_cnt <= byte_cnt + 32'd1;
      end
    end
  end
endmodule
