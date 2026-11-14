/*********************************************************************
 * ax_debounce.v -- 按键/拨码公共消抖（官方件；45-S1 起统一参数口径）
 *
 * 语义（低有效：松开=1 / 按下=0）：
 *   button_out      消抖后的稳定电平
 *   button_negedge  按下沿（1 -> 0，单拍）
 *   button_posedge  松开沿（0 -> 1，单拍）
 *
 * 计数阈值 = MAX_TIME(ms) * 1000 * FREQ(MHz)
 *   本例：20ms @ 50MHz = 1,000,000 拍（本工程 7 处实例统一用这一组参数）
 *
 * ★ N（计数器位宽）必须满足：N >= ceil(log2(MAX_TIME*1000*FREQ))
 *   20ms @ 50MHz 需 20 位（2^20 = 1,048,576 > 1,000,000）。
 *   若将来改大 MAX_TIME 而不同步加 N，计数会在到达阈值前回绕，
 *   表现为「消抖时间被静默截短」—— 必须同步修改。
 *********************************************************************/
module  ax_debounce 
(
    input       clk, 
    input       rst, 
    input       button_in,
    output reg  button_posedge,
    output reg  button_negedge,
    output reg  button_out
);
//// ---------------- internal constants --------------
parameter N = 20 ;           // debounce timer bitwidth (>= log2(MAX_TIME*1000*FREQ))
parameter FREQ = 50;         //model clock :Mhz
parameter MAX_TIME = 20;     //ms
localparam TIMER_MAX_VAL =   MAX_TIME * 1000 * FREQ;
////---------------- internal variables ---------------
reg  [N-1 : 0]  q_reg;      // timing regs
reg  [N-1 : 0]  q_next;
reg DFF1, DFF2;             // input flip-flops
wire q_add;                 // control flags
wire q_reset;
reg button_out_d0;
//// ------------------------------------------------------

////contenious assignment for counter control
assign q_reset = (DFF1  ^ DFF2);          // xor input flip flops to look for level chage to reset counter
assign q_add = ~(q_reg == TIMER_MAX_VAL); // add to counter when q_reg msb is equal to 0
    
//// combo counter to manage q_next 
always @ ( q_reset, q_add, q_reg)
begin
    case( {q_reset , q_add})
        2'b00 :
                q_next <= q_reg;
        2'b01 :
                q_next <= q_reg + 1;
        default :
                q_next <= { N {1'b0} };
    endcase     
end

//// Flip flop inputs and q_reg update
always @ ( posedge clk or posedge rst)
begin
    if(rst == 1'b1)
    begin
        DFF1 <= 1'b0;
        DFF2 <= 1'b0;
        q_reg <= { N {1'b0} };
    end
    else
    begin
        DFF1 <= button_in;
        DFF2 <= DFF1;
        q_reg <= q_next;
    end
end

//// counter control
always @ ( posedge clk or posedge rst)
begin
	if(rst == 1'b1)
		button_out <= 1'b1;
    else if(q_reg == TIMER_MAX_VAL)
        button_out <= DFF2;
    else
        button_out <= button_out;
end

always @ ( posedge clk or posedge rst)
begin
	if(rst == 1'b1)
	begin
		button_out_d0 <= 1'b1;
		button_posedge <= 1'b0;
		button_negedge <= 1'b0;
	end
	else
	begin
		button_out_d0 <= button_out;
		button_posedge <= ~button_out_d0 & button_out;
		button_negedge <= button_out_d0 & ~button_out;
	end	
end
endmodule


