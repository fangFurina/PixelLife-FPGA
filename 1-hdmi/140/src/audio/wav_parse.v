`timescale 1ns/1ps
/*********************************************************************
 * wav_parse.v -- P5a Step3: RIFF/WAVE 头部字节流解析器 (30 工程用)
 * 契约: 扫描窗口字节流(每字节一拍 byte_en 脉冲, 顺序喂入), 窗口 <=1024 字节;
 *       window_end = 扫描方提前终止(文件过小), 电平置位即强制结束。
 * 输出: done(1 拍脉冲) + ok:
 *       ok=1 => fmt 合法(PCM=1 / 2ch / 48000Hz / 16bit) 且 data 段已定位,
 *               data_off = data 块 payload 的文件内字节偏移(<=1024);
 *       ok=0 => 非法 RIFF/WAVE / fmt 字段不符 / data 未定位 / 窗口耗尽。
 * 设计要点: data 偏移不做 44 假设 -- ffmpeg(Lavf) 转码产物在 fmt 后插 LIST/INFO
 *       元数据块(OUT48 实测 data 偏移=70), 必须逐块走查(含奇数块 +1 填充字节);
 *       data 块不跳读 payload(可能数 GB); fmt 字段不符即 fast-fail(校验败=跳下一曲);
 *       规范 WAV fmt 必在 data 之前, data 先到而 fmt 未定位 = 判不合法。
 *********************************************************************/
module wav_parse(
  input  wire        clk,
  input  wire        rst,
  input  wire        byte_en,
  input  wire [7:0]  byte_data,
  input  wire        window_end,
  output reg         done,
  output reg         ok,
  output reg  [15:0] data_off
);
  localparam [2:0] S_SIG  = 3'd0,  // 12 字节文件头: "RIFF"+尺寸(忽略)+"WAVE"
                   S_CID  = 3'd1,  // 块 ID(4 字节)
                   S_CSZ  = 3'd2,  // 块尺寸(4 字节 LE) -> 派发
                   S_FMT  = 3'd3,  // fmt 载荷前 16 字节采集
                   S_SKIP = 3'd4,  // 载荷剩余 + 奇数块填充字节跳读
                   S_OFF  = 3'd5;  // 终态保持
  localparam [15:0] WIN_MAX = 16'd1024;

  reg [2:0]   state;
  reg [10:0] idx;                   // 已消费字节总数(窗口内)
  reg [4:0]   bcnt;                  // 块内字节计数(SIG 0..11 / CID+CSZ 0..3 / FMT 0..15)
  reg [3:0] id_is_fmt,id_is_data;
  reg [10:0] csz;reg csz_hi1,csz_hi2,csz_hi3;
 wire csz_high=csz_hi1|csz_hi2|csz_hi3;
  reg [10:0] skip_left;
  reg         in_fmt;                // 当前跳读载荷属于 fmt 块(完成时校验字段)
  reg [9:0] fmt_eq;

  wire fields_ok=&fmt_eq;
  wire id_fmt=&id_is_fmt; // "fmt "
  wire id_data=&id_is_data; // "data"

  function [10:0] cap_skip;input [10:0] n;begin cap_skip=n>11'd1024 ? 11'd1024:n;end endfunction
  task fail; begin done<=1'b1; ok<=1'b0; state<=S_OFF; end endtask
  task pass; begin done<=1'b1; ok<=1'b1; state<=S_OFF; end endtask

  always @(posedge clk or posedge rst) begin
    if(rst) begin
      state<=S_SIG; idx<=16'd0; bcnt<=5'd0; in_fmt<=1'b0;
      id_is_fmt<=0;id_is_data<=0; csz<=0;csz_hi1<=0;csz_hi2<=0;csz_hi3<=0; skip_left<=32'd0;
      fmt_eq<=10'b1011001010;
      done<=1'b0; ok<=1'b0; data_off<=16'hFFFF;
    end else begin
      done<=1'b0;
      if(state!=S_OFF && (window_end || idx>=WIN_MAX)) begin
        fail;
      end else if(byte_en) begin
        idx<=idx+16'd1;
        case(state)
          // ---- 文件头 12 字节 ----
          S_SIG: begin
            if(bcnt<5'd4) begin
              // "RIFF": 52 49 46 46
              if((bcnt==5'd0&&byte_data!=8'h52)||(bcnt==5'd1&&byte_data!=8'h49)||
                 (bcnt==5'd2&&byte_data!=8'h46)||(bcnt==5'd3&&byte_data!=8'h46)) fail;
              else bcnt<=bcnt+5'd1;
            end else if(bcnt<5'd8) begin
              bcnt<=bcnt+5'd1;               // 4..7: RIFF 尺寸, 不校验
            end else if(bcnt<5'd11) begin
              // "WAV": 57 41 56
              if((bcnt==5'd8 &&byte_data!=8'h57)||(bcnt==5'd9 &&byte_data!=8'h41)||
                 (bcnt==5'd10&&byte_data!=8'h56)) fail;
              else bcnt<=bcnt+5'd1;
            end else begin
              if(byte_data!=8'h45) fail;     // 'E'
              else begin state<=S_CID; bcnt<=5'd0; end
            end
          end
          // ---- 块 ID 4 字节 ----
          S_CID: begin
            case(bcnt)
              5'd0: begin id_is_fmt[0]<=(byte_data==8'h66);id_is_data[0]<=(byte_data==8'h64); bcnt<=5'd1; end
              5'd1: begin id_is_fmt[1]<=(byte_data==8'h6D);id_is_data[1]<=(byte_data==8'h61); bcnt<=5'd2; end
              5'd2: begin id_is_fmt[2]<=(byte_data==8'h74);id_is_data[2]<=(byte_data==8'h74); bcnt<=5'd3; end
              default: begin id_is_fmt[3]<=(byte_data==8'h20);id_is_data[3]<=(byte_data==8'h61); bcnt<=5'd0; state<=S_CSZ; end
            endcase
          end
          // ---- 块尺寸 4 字节 LE -> 派发 ----
          S_CSZ: begin
            case(bcnt)
              5'd0: begin csz[7:0]<=byte_data;   bcnt<=5'd1; end
              5'd1: begin csz[10:8]<=byte_data[2:0];csz_hi1<=|byte_data[7:3];  bcnt<=5'd2; end
              5'd2: begin csz_hi2<=|byte_data; bcnt<=5'd3; end
              default: begin
                csz_hi3<=|byte_data;
                bcnt<=5'd0;
                if(id_fmt) begin
                  state<=S_FMT;
                end else if(id_data) begin
                  if(fields_ok) begin data_off<=idx+16'd1; pass; end
                  else fail;
                end else begin
                  // 其他块: 跳载荷+奇数填充; R=csz+pad, R=0 直接回 S_CID 不吞下一块头
                  if(csz[0]) begin
                    skip_left<=csz_high ? 11'd1024:cap_skip(csz);              // R-1 = csz+1-1
                  end else begin
                    skip_left<=csz_high ? 11'd1024:cap_skip(csz-11'd1);        // R-1
                  end
                  if(csz_high || csz!=11'd0) state<=S_SKIP;
                  else state<=S_CID;
                end
              end
            endcase
          end
          // ---- fmt 载荷前 16 字节 ----
          S_FMT: begin
            case(bcnt)
              5'd0:  begin fmt_eq[0]<=(byte_data==8'h01);   bcnt<=bcnt+5'd1; end
              5'd1:  begin fmt_eq[1]<=(byte_data==8'h00);  bcnt<=bcnt+5'd1; end
              5'd2:  begin fmt_eq[2]<=(byte_data==8'h02);    bcnt<=bcnt+5'd1; end
              5'd3:  begin fmt_eq[3]<=(byte_data==8'h00);   bcnt<=bcnt+5'd1; end
              5'd4:  begin fmt_eq[4]<=(byte_data==8'h80);  bcnt<=bcnt+5'd1; end
              5'd5:  begin fmt_eq[5]<=(byte_data==8'hBB); bcnt<=bcnt+5'd1; end
              5'd6:  begin fmt_eq[6]<=(byte_data==8'h00);bcnt<=bcnt+5'd1; end
              5'd7:  begin fmt_eq[7]<=(byte_data==8'h00);bcnt<=bcnt+5'd1; end
              5'd8,5'd9,5'd10,5'd11,5'd12,5'd13: bcnt<=bcnt+5'd1; // 平均码率/对齐, 不校验
              5'd14: begin fmt_eq[8]<=(byte_data==8'h10);  bcnt<=bcnt+5'd1; end
              5'd15: begin
                fmt_eq[9]<=(byte_data==8'h00);
                bcnt<=5'd0;
                // 剩余待跳 R = (csz-16) + 奇数填充; skip_left=R-1, R=0 直接校验;
                // 计数错 1 拍就会吞下一块头(奇数 csz 场景), TB 用例覆盖
                if(!csz_high && csz<11'd16) begin
                  fail;                          // fmt 载荷不足 16 字节, 字段不可校验
                end else if(!csz_high && csz==11'd16) begin
                  if(fields_ok) begin in_fmt<=1'b0; state<=S_CID; end
                  else fail;
                end else begin
                  in_fmt<=1'b1;
                  skip_left<=csz_high ? 11'd1024:cap_skip(csz[0] ? csz-11'd16:csz-11'd17);
                  state<=S_SKIP;
                end
              end
              default: bcnt<=5'd0;
            endcase
          end
          // ---- 载荷跳读(本态消费的字节均属载荷/填充) ----
          S_SKIP: begin
            if(skip_left==11'd0) begin
              // 最后一个载荷字节已在本拍消费, 现在校验/转移
              if(in_fmt) begin
                in_fmt<=1'b0;
                if(fields_ok) begin state<=S_CID; bcnt<=5'd0; end
                else fail;
              end else begin
                state<=S_CID; bcnt<=5'd0;
              end
            end else begin
              skip_left<=skip_left-11'd1;
            end
          end
          default: ;  // S_OFF: 终态保持
        endcase
      end
    end
  end
endmodule
