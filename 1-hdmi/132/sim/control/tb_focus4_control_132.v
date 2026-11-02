`timescale 1ns/1ps
module tb_focus4_control_132;
reg clk=0;always #5 clk=~clk;
reg rst=0,valid=0,scene=0,play=0;reg[2:0] cmd=0;
wire[2:0] mode;wire[1:0] choice;wire[3:0] mt,mu,st,su;wire done;
integer ticks=0;
pomodoro_ctrl #(.SECOND_TICKS(4)) d(.clk(clk),.rst_n(rst),.frame_tick(1'b1),.cmd_valid(valid),.cmd(cmd),.scene_on(scene),.play_ready(play),.start_permit(1'b1),.show_info(1'b1),.completion_ready(1'b1),.ui_mode(mode),.focus(choice),.min_t(mt),.min_u(mu),.sec_t(st),.sec_u(su),.fade(),.border_bright(),.start_tg(),.sel_tg(),.ok_tg(),.finished(done));
task key;input[2:0] c;begin @(negedge clk);cmd=c;valid=1;@(negedge clk);valid=0;end endtask
task reset;begin rst=0;repeat(3)@(negedge clk);rst=1;end endtask
integer i;
initial begin
 reset;key(7);if(mode!=0)$fatal(1,"removed command7 acted");key(1);key(2);if(choice!=3)$fatal(1,"wrap to fourth");key(3);if(choice!=0)$fatal(1,"wrap to first");
 for(i=0;i<3;i=i+1)begin
  if(i!=0)key(3);key(4);
  case(i)0:if({mt,mu,st,su}!=16'h2500)$fatal(1,"25min");1:if({mt,mu,st,su}!=16'h1000)$fatal(1,"10min");2:if({mt,mu,st,su}!=16'h0500)$fatal(1,"5min");endcase
  key(1);
 end
 key(3);key(4);if({mt,mu,st,su}!=16'h0015)$fatal(1,"15s initial");
 repeat(80)@(negedge clk);if({mt,mu,st,su}!=16'h0015 || mode!=4)$fatal(1,"timer ran during loading");
 scene=1;play=1;while(mode!=2)@(negedge clk);
 ticks=0;while(!done)begin @(posedge clk);#1;ticks=ticks+1;if(ticks>60)$fatal(1,"late completion");end
 if(ticks!=60 || {mt,mu,st,su}!=0)$fatal(1,"15 seconds boundary %0d",ticks);
 if(mode!=3)$fatal(1,"no reminder");key(4);if(mode!=0)$fatal(1,"close reminder");
 $display("FOCUS4_CONTROL_132 PASS 25min 10min 5min 15s wait boundary release7");$finish;
end
initial begin #100000;$fatal(1,"timeout");end
endmodule
