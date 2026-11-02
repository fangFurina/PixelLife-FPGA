`timescale 1ns/1ps
/*********************************************************************
 * baud_tick.v -- 115200 波特率节拍发生器（D02 UART 观测地基 S1 复用件）
 *
 * 来源: a_code/2-demo/2-micu/07_uart_baud/07_notes/code/src/baud_tick.v
 *       （米醋课程第07课；96-a1-02 R1: baud_cnt 32 位收窄为可达域 $clog2 位，
 *        终值比较/回零/tick 语义逐拍等价——探针证据 run_td/96_r1_probe/）
 * 用途: 为 uart_tx 提供 CLKS_PER_BIT=50_000_000/115_200=434 的单拍节拍。
 * 时钟: clk 域（50MHz 晶振），无跨域逻辑。
 * 引用日期: 2026-09-09
 *********************************************************************/
module baud_tick #(
    parameter integer CLK_FREQ_HZ = 50_000_000,
    parameter integer BAUD_RATE   = 115_200
)(
    input  wire clk,
    input  wire rst_n,
    output reg  tick
);
    localparam integer CLKS_PER_BIT = CLK_FREQ_HZ / BAUD_RATE;
    // 96-a1-02 R1: reachable domain 0..CLKS_PER_BIT-1 -> clog2 bits (min 1).
    localparam integer CNT_W = (CLKS_PER_BIT <= 2) ? 1 : $clog2(CLKS_PER_BIT);
    reg [CNT_W-1:0] baud_cnt;

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            baud_cnt <= {CNT_W{1'b0}};
            tick     <= 1'b0;
        end else if (baud_cnt == CLKS_PER_BIT - 1) begin
            baud_cnt <= {CNT_W{1'b0}};
            tick     <= 1'b1;
        end else begin
            baud_cnt <= baud_cnt + 1'b1;
            tick     <= 1'b0;
        end
    end
endmodule
