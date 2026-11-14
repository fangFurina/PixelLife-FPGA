`timescale 1ns/1ps
module tb_focus_clock_boundary;
reg clk=0;always #12.5 clk=~clk;reg rst=0;wire [3:0] mt,mu,st,su;
pomodoro_ctrl d(.clk(clk),.rst_n(rst),.frame_tick(1'b0),.cmd_valid(1'b0),.cmd(3'd0),.scene_on(1'b1),.play_ready(1'b1),.start_permit(1'b1),.show_info(1'b1),
.ui_mode(),.focus(),.min_t(mt),.min_u(mu),.sec_t(st),.sec_u(su),.fade(),.border_bright(),.start_tg(),.sel_tg(),.ok_tg(),.finished());
initial begin repeat(3)@(negedge clk);rst=1;
if(d.SECOND_LAST!=39999999)$fatal(1,"production divider wrong");
@(negedge clk);d.state=1;d.seen_scene=1;d.mt=2;d.mu=5;d.st=0;d.su=0;d.subsec=39999998;
@(posedge clk);#1;if({mt,mu,st,su}!=16'h2500 || d.subsec!=39999999)$fatal(1,"early tick");
@(posedge clk);#1;if({mt,mu,st,su}!=16'h2459 || d.subsec!=0)$fatal(1,"40million boundary");
$display("PRODUCTION_40MHZ SECOND_BOUNDARY PASS");$finish;
end endmodule
