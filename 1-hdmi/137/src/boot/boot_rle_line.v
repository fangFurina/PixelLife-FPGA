`timescale 1ns/1ps
// V17 scanline decoder. A command RAM supplies one registered 32-bit word.
// The transaction owns one output page until done; no global video timing changes.
// Token: [15:9] palette index, [8:0] length minus one. Low halfword first.
module boot_rle_line(
    input wire clk,input wire rst,
    input wire start,input wire page,input wire [1:0] prefix_words,
    output wire [7:0] command_addr,input wire [31:0] command_data,
    output wire pixel_we,output wire [10:0] pixel_addr,
    output wire [6:0] pixel_data,
    output wire busy,output reg done,output reg error
);
    localparam IDLE=0,WAIT_RAM=1,LOAD=2,EMIT=3,NEXT_WORD=4,CHECK_RUN=5;
    reg [2:0] state;
    reg [7:0] address;
    reg [31:0] word_q;
    reg half_q,page_q;
    reg [9:0] x;
    reg [8:0] remain;
    reg [6:0] color;
    reg last_pixel,last_run_pixel,invalid_run;
    wire [15:0] token=half_q ? word_q[31:16]:word_q[15:0];
    assign command_addr=address;
    assign busy=state!=IDLE;
    assign pixel_we=state==EMIT && !error;
    assign pixel_addr={page_q,x};
    assign pixel_data=color;
    always @(posedge clk or posedge rst) begin
        if(rst)begin state<=IDLE;address<=0;word_q<=0;half_q<=0;page_q<=0;
            x<=0;remain<=0;color<=0;done<=0;error<=0;
            last_pixel<=0;last_run_pixel<=0;invalid_run<=0;end
        else begin
            done<=0;
            case(state)
            IDLE: if(start)begin address<={6'd0,prefix_words};page_q<=page;
                x<=0;half_q<=0;error<=0;last_pixel<=0;state<=WAIT_RAM;end
            WAIT_RAM: state<=NEXT_WORD;
            NEXT_WORD: begin word_q<=command_data;state<=LOAD;end
            LOAD: begin
                // Pipeline the bounds check before it controls the125MHz FSM.
                invalid_run<=({1'b0,x}+{2'd0,token[8:0]}+11'd1)>11'd800;
                color<=token[15:9];remain<=token[8:0];
                last_run_pixel<=token[8:0]==0;state<=CHECK_RUN;
            end
            CHECK_RUN:begin
                if(invalid_run)begin
                    error<=1;done<=1;state<=IDLE;
                end else state<=EMIT;
            end
            EMIT: begin
                if(last_pixel)begin done<=1;state<=IDLE;end
                else begin
                    x<=x+1'b1;
                    last_pixel<=x==10'd798;
                    last_run_pixel<=remain==9'd1;
                    if(!last_run_pixel)remain<=remain-1'b1;
                    else if(!half_q)begin half_q<=1;state<=LOAD;end
                    else if(address==8'd255)begin error<=1;done<=1;state<=IDLE;end
                    else begin address<=address+1'b1;half_q<=0;state<=WAIT_RAM;end
                end
            end
            default:begin error<=1;done<=1;state<=IDLE;end
            endcase
        end
    end
endmodule
