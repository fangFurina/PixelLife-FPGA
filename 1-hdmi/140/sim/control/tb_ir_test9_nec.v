`timescale 1ns/1ps
module tb_ir_test9_nec;
parameter CPU=1;reg clk=0,rst_n=0,ir=1;always #10 clk=~clk;
wire fv,rv,tick,test9;wire [7:0] cmd,addr;
ir_nec_dec #(.CLK_PER_US(CPU)) dec(.clk(clk),.rst_n(rst_n),.ir_in(ir),.key_cmd(cmd),.key_addr(addr),.frame_valid(fv),.repeat_valid(rv),.us_tick(tick));
ir_keymap #(.FOCUS_TIMER(1)) keys(.clk(clk),.rst_n(rst_n),.us_tick(tick),.mode_audio(1'b0),.frame_valid(fv),.repeat_valid(rv),.key_addr(addr),.key_cmd(cmd),.test_timer_req(test9));
wire [3:0] mt,mu,st,su;wire [2:0] mode;integer n=0;
always @(posedge clk)if(test9)n=n+1;
pomodoro_ctrl #(.SECOND_TICKS(100)) timer(.clk(clk),.rst_n(rst_n),.frame_tick(1'b0),.cmd_valid(test9),.cmd(3'd7),.scene_on(1'b0),.play_ready(1'b0),.start_permit(1'b1),.show_info(1'b1),.completion_ready(1'b1),.ui_mode(mode),.min_t(mt),.min_u(mu),.sec_t(st),.sec_u(su));
    task level;input value;input integer us;
        begin ir=value;repeat(us*CPU)@(posedge clk);#1;end
    endtask
    task sendraw;
        input [31:0] data;input integer count;input integer mark;
        input integer space0;input integer space1;input integer stop;
        integer b;
        begin
            level(0,9000);level(1,4500);
            for(b=0;b<count;b=b+1)begin level(0,mark);level(1,data[b]?space1:space0);end
            if(stop>0)level(0,stop);
            level(1,10000);
        end
    endtask
    task frame;input [7:0] a,c;
        begin sendraw({~c,c,~a,a},32,560,560,1690,560);end
    endtask
    task repeat_frame;
        begin level(0,9000);level(1,2250);level(0,560);level(1,10000);end
    endtask

initial begin repeat(5)@(negedge clk);rst_n=1;level(1,100);
frame(0,8'h09);if(n!=1 || cmd!=8'h09 || addr!=0 || {mt,mu,st,su}!=16'h0010 || mode!=4)$fatal(1,"NEC9 did not load WAIT00:10");
repeat_frame;if(n!=1)$fatal(1,"repeat restarted timer");frame(1,8'h09);if(n!=1)$fatal(1,"wrong address accepted");
$display("IR_TEST9_NEC addr00 cmd09 -> WAIT00:10 PASS");$finish;end
endmodule
