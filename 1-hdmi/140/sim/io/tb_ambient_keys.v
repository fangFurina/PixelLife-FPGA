`timescale 1ns/1ps
module tb_ambient_keys;
 reg clk=0,rst=0;always #10 clk=~clk;
 reg valid=0,repeat_v=0,up=0,dn=0,obj=0,toggle=0,ambient_valid=0,sample=0;
 reg browse=0;reg [7:0] cmd=0;reg [3:0] target=5;
 wire mapped_toggle,auto_mode;wire [3:0] bright,contrast;
 ir_keymap #(.ANIMATION(1),.AMBIENT(1)) map(
 .clk(clk),.rst_n(rst),.us_tick(1'b0),.mode_audio(1'b0),
 .frame_valid(valid),.repeat_valid(repeat_v),.key_addr(8'd0),.key_cmd(cmd),.auto_brightness_req(mapped_toggle));
 key_route #(.INTERACTIVE(1),.AMBIENT(1)) route(
 .clk(clk),.rst_n(rst),.mode_audio(1'b0),.k2_press(1'b0),.k3_press(1'b0),.k4_press(1'b0),
 .param_sel(1'b0),.browse_mode(browse),.image_busy(1'b0),.image_ack(1'b0),.image_cancel(1'b0),
 .ir_action_valid(1'b0),.ir_action(3'd7),.ir_tone_req(1'b0),.ir_param_up(up),.ir_param_dn(dn),
 .ir_param_obj(obj),.ir_trk_next(1'b0),.ir_trk_prev(1'b0),
 .ambient_valid(ambient_valid),.ambient_sample(sample),.ambient_target(target),
 .ir_auto_brightness(toggle || mapped_toggle),.brightness_auto(auto_mode),.bright_lvl(bright),.contrast_lvl(contrast));
 task pulse;input integer k;begin
 @(negedge clk);up=(k==0);dn=(k==1);obj=(k==2);toggle=(k==3);sample=(k==4);
 @(negedge clk);up=0;dn=0;obj=0;toggle=0;sample=0;#1;
 end endtask
 task check;input integer b,c,a;begin if(bright!=b || contrast!=c || auto_mode!=a)
 $fatal(1,"policy expected %0d/%0d/%0d got %0d/%0d/%0d",b,c,a,bright,contrast,auto_mode);end endtask
 initial begin
 repeat(4)@(negedge clk);rst=1;check(5,5,0);
 ambient_valid=1;#1;check(5,5,1);target=4;pulse(4);check(4,5,1);
 pulse(0);check(5,5,0);target=6;pulse(4);check(5,5,0);
 pulse(3);check(5,5,1);pulse(4);check(6,5,1);
 pulse(2);pulse(1);check(6,4,1); // contrast adjustment keeps AUTO
 browse=1;repeat(4)@(negedge clk);pulse(0);check(6,4,1);
 browse=0;repeat(4)@(negedge clk);pulse(2);pulse(1);check(5,4,0);
 pulse(3);ambient_valid=0;#1;check(5,4,0);pulse(4);check(5,4,0);
 ambient_valid=1;pulse(4);check(6,4,1);
 // Fresh digit 4 switches once; repeat frames and same full frame do not.
 @(negedge clk);cmd=8'h44;valid=1;@(negedge clk);valid=0;
 repeat(3)@(negedge clk);check(6,4,0);
 repeat_v=1;@(negedge clk);repeat_v=0;repeat(3)@(negedge clk);check(6,4,0);
 valid=1;@(negedge clk);valid=0;repeat(3)@(negedge clk);check(6,4,0);
 target=9;pulse(3);repeat(8)pulse(4);check(9,4,1);
 target=1;repeat(8)pulse(4);check(1,4,1);
 ambient_valid=0;target=9;pulse(4);check(1,4,0);
 pulse(0);check(2,4,0);ambient_valid=1;pulse(4);check(2,4,0);
 $display("AMBIENT_KEYS_PASS modes contrast menu fresh4 repeat offline hold automatic1_to9");$finish;
 end
 initial begin #100000;$fatal(1,"keys timeout");end
endmodule
