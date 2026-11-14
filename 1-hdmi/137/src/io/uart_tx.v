`timescale 1ns/1ps
/*********************************************************************
 * uart_tx.v -- UART 8N1 发送位引擎（D02 UART 观测地基 S1 复用件）
 *
 * 来源: a_code/2-demo/2-micu/08_uart_tx/08_notes/code/src/uart_tx.v
 *       （米醋课程第08课，原样复制，代码一字未改；仅加本注释头）
 * 验收背书: 该课讲义记载"板级基线已在 COM4 连续收到文本 U/HEX 55，约1秒一次"
 *           → 位引擎 + D12 引脚方向均经上板实测。
 * 契约: start 仅空闲时一拍有效；接单即锁存 data；busy 覆盖整帧；
 *       done 完成时高一拍；忙时新请求被忽略(drop-new)；LSB first。
 * 时钟: clk 域；节拍由 baud_tick 提供。
 * 引用日期: 2026-09-09
 *********************************************************************/
module uart_tx (
    input  wire       clk,
    input  wire       rst_n,
    input  wire       tick,
    input  wire       start,
    input  wire [7:0] data,
    output reg        tx,
    output reg        busy,
    output reg        done
);
    reg [3:0] phase;
    reg [7:0] data_latched;

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            tx           <= 1'b1;
            busy         <= 1'b0;
            done         <= 1'b0;
            phase        <= 4'd0;
            data_latched <= 8'd0;
        end else begin
            done <= 1'b0;

            if (!busy) begin
                tx <= 1'b1;
                if (start) begin
                    data_latched <= data;
                    busy         <= 1'b1;
                    phase        <= 4'd0;
                end
            end else if (tick) begin
                case (phase)
                    4'd0: begin
                        tx    <= 1'b0;
                        phase <= 4'd1;
                    end
                    4'd1, 4'd2, 4'd3, 4'd4,
                    4'd5, 4'd6, 4'd7, 4'd8: begin
                        tx    <= data_latched[phase-1'b1];
                        phase <= phase + 1'b1;
                    end
                    4'd9: begin
                        tx    <= 1'b1;
                        phase <= 4'd10;
                    end
                    default: begin
                        tx    <= 1'b1;
                        busy  <= 1'b0;
                        done  <= 1'b1;
                        phase <= 4'd0;
                    end
                endcase
            end
        end
    end
endmodule
