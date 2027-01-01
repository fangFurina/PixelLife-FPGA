`timescale 1ns/1ps
module tb_ir_anim_key;
  reg clk=0,rst=0,mode=1,fv=0,rv=0;
  reg [7:0] addr=0,cmd=0;
  always #10 clk=~clk;
  wire req,action_valid;
  wire [2:0] action,status;
  wire car;
  integer presses=0,actions=0;
  ir_keymap #(.ANIMATION(1),.RELEASE_MS(2)) dut(.clk(clk),.rst_n(rst),
    .us_tick(1'b1),.mode_audio(mode),.frame_valid(fv),.repeat_valid(rv),
    .key_addr(addr),.key_cmd(cmd),.anim_req(req),.action_valid(action_valid),
    .action(action),.map_status(status),.tone_req(),.rst_req(),.osd_req(),.car_req(car));
  always @(posedge clk)begin
    if(req)begin presses=presses+1;mode<=0;end
    if(action_valid)actions=actions+1;
  end
  task send;input [7:0] a,c;
    begin @(negedge clk);addr=a;cmd=c;fv=1;@(negedge clk);fv=0;repeat(5)@(negedge clk);end
  endtask
  initial begin
    repeat(4)@(negedge clk);rst=1;repeat(4)@(negedge clk);
    send(0,8'h0D);if(presses!=1 || mode!=0)$fatal(1,"FAIL hash-anim in audio mode (92-a4)");
    send(0,8'h0D);if(presses!=1)$fatal(1,"FAIL held full-frame after forced mode change");
    @(negedge clk);rv=1;@(negedge clk);rv=0;
    repeat(4)@(negedge clk);if(presses!=1)$fatal(1,"FAIL repeat hash");
    repeat(2010)@(negedge clk);send(0,8'h0D);
    if(presses!=2)$fatal(1,"FAIL released hash");
    send(1,8'h0D);if(presses!=2 || status!=3)$fatal(1,"FAIL invalid address");
    send(0,8'h0D);if(presses!=3)$fatal(1,"FAIL valid after wrong address");
    send(0,8'h47);send(0,8'h0D);if(presses!=4)$fatal(1,"FAIL dedicated request switch");
    if(actions!=0)$fatal(1,"FAIL hash-anim leaked into menu command");
    $display("IR_ANIM_KEY_PASS requests=4 repeat_requests=0 mode_independent=1");$finish;
  end
endmodule
