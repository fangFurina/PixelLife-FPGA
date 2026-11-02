`timescale 1ns/1ps
module tb_ir_test9;
reg clk=0;always #5 clk=~clk;
reg rst=0,fv=0,rep=0;reg [7:0] key=0,addr=0;wire timer,anim,ambient,av,test9;wire [2:0] action;
ir_keymap #(.ANIMATION(1),.AMBIENT(1),.FOCUS_TIMER(1)) d(.clk(clk),.rst_n(rst),.us_tick(1'b1),.mode_audio(1'b0),
.frame_valid(fv),.repeat_valid(rep),.key_addr(addr),.key_cmd(key),.timer_req(timer),.test_timer_req(test9),.anim_req(anim),.auto_brightness_req(ambient),.action_valid(av),.action(action),
.map_status(),.tone_req(),.rst_req(),.osd_req(),.car_req(),.param_up_req(),.param_dn_req(),.poetry_req(),.param_obj_req());
task send;input [7:0] k;begin @(negedge clk);key=k;fv=1;@(posedge clk);#1;@(negedge clk);fv=0;end endtask
initial begin repeat(3)@(negedge clk);rst=1;
send(8'h09);if(test9 || timer || av)$fatal(1,"released digit9 must not act");
send(8'h09);if(test9)$fatal(1,"digit9 dedup");
addr=1;send(8'h09);if(test9)$fatal(1,"digit9 address");addr=0;
send(8'h43);if(!timer || av)$fatal(1,"six opens timer only");
send(8'h43);if(timer)$fatal(1,"six dedup");rep=1;repeat(4)@(negedge clk);if(timer)$fatal(1,"no repeat");rep=0;
send(8'h44);if(!ambient || timer)$fatal(1,"four remains ALS");send(8'h0d);if(!anim || timer)$fatal(1,"hash remains scene");
send(8'h08);if(!av || action!=5)$fatal(1,"left");send(8'h5a);if(!av || action!=6)$fatal(1,"right");
send(8'h1c);if(!av || action!=1)$fatal(1,"confirm");send(8'h16);if(!av || action!=2)$fatal(1,"back");
addr=1;send(8'h43);if(timer)$fatal(1,"wrong address");
$display("IR_TEST9 ALL PASS");$finish;end
endmodule
