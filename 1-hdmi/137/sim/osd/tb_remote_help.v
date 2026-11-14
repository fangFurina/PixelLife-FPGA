`timescale 1ns/1ps
module tb_remote_help;
 reg clk=0,rst=0,on=0;reg [82:0] av=0;wire [82:0] q;
 always #5 clk=~clk;
 remote_help_overlay dut(.clk(clk),.rst_n(rst),.active(on),.av_in(av),.av_out(q));
 reg [23:0] bg[0:479999],gold[0:479999];reg [82:0] e0,e1,e2,expectation;
 integer checks=0,cycles=0,x,y,i,idx;reg [23:0] expected_rgb;
 task drive;input integer xx,yy;input de,help;input [23:0] color,want;
 begin
  @(negedge clk);av={color,xx[0],yy[0],de,xx[10:0],yy[10:0],xx[1],xx[15:0],yy[15:0],yy[1]};on=help;
  expectation={want,av[58:0]};
  @(posedge clk);e2=e1;e1=e0;e0=expectation;#1;
  if(cycles>=2)begin
   if(q!==e2)$fatal(1,"HELP_PIXEL_MISMATCH x=%0d y=%0d got=%h expected=%h",xx,yy,q,e2);
   checks=checks+1;
  end
  cycles=cycles+1;
 end endtask
 initial begin
  $readmemh("background.hex",bg);$readmemh("help_expected.hex",gold);
  #1;rst=0;#20;rst=1;
  for(y=0;y<600;y=y+1)for(x=0;x<800;x=x+1)begin idx=y*800+x;drive(x,y,1,1,bg[idx],gold[idx]);end
  // No DE/no help must preserve the ENTIRE AV tuple, at all11-bit coordinates.
  for(i=0;i<4096;i=i+1)drive((i*719)%2048,(i*997)%2048,i[0],0,i*777,i*777);
  for(i=0;i<2048;i=i+1)drive(i,2047-i,0,1,i*333,i*333);
  for(i=0;i<4;i=i+1)drive(0,0,0,0,0,0);
  $display("REMOTE_HELP_PIXEL PASS checks=%0d all AV fields and full coordinate guards",checks);$finish;
 end
 initial begin #10000000;$fatal(1,"help timeout");end
endmodule

module tb_help_control;
 reg c=0,p=0,r=0,toggle=0,ready=0,cs=0,cp=0,frame=0;wire blocked,active;
 always #5 c=~c;always #7 p=~p;
 remote_help_control dut(.sys_clk(c),.sys_rst_n(r),.pix_clk(p),.pix_rst_n(r),.key_toggle(toggle),.ready_pix(ready),.clear_sys(cs),.clear_pix(cp),.frame_tick(frame),.blocked(blocked),.active(active));
 task key;begin @(negedge c);toggle=1;@(negedge c);toggle=0;repeat(8)@(negedge p);end endtask
 task vf;begin @(negedge p);frame=1;@(negedge p);frame=0;end endtask
 initial begin
  #1;r=0;#20;r=1;key;vf;if(blocked || active)$fatal(1,"boot guard");
  ready=1;repeat(5)@(negedge c);key;if(!blocked || active)$fatal(1,"frame atomic open");
  vf;if(!active)$fatal(1,"open failed");key;if(blocked || !active)$fatal(1,"frame atomic close");vf;if(active)$fatal;
  key;vf;if(!active)$fatal;cs=1;cp=1;repeat(8)@(negedge p);vf;if(active || blocked)$fatal(1,"reminder close");
  cs=0;cp=0;key;vf;if(!active)$fatal;@(negedge c);r=0;#1;if(active || blocked)$fatal(1,"reset failed");
  $display("REMOTE_HELP_CONTROL PASS boot, frame atomicity, reminder priority, reset");$finish;
 end
endmodule

module tb_help_keys;
 reg clk=0,rst=0,valid=0,repeat_key=0,help=0;reg [7:0] cmd=0,addr=0;
 wire av,tone,reset_req,help_req,car,anim,up,dn,obj,als,timer,testtimer,vol,mute;wire [2:0] action,status;
 always #5 clk=~clk;
 ir_keymap #(.HELP(1),.VOLUME(1),.ANIMATION(1),.AMBIENT(1),.FOCUS_TIMER(1),.RELEASE_MS(1)) dut(
 .clk(clk),.rst_n(rst),.us_tick(1'b1),.mode_audio(1'b0),.help_active(help),.frame_valid(valid),.repeat_valid(repeat_key),.key_addr(addr),.key_cmd(cmd),
 .action_valid(av),.action(action),.map_status(status),.volume_req(vol),.tone_req(tone),.rst_req(reset_req),.osd_req(help_req),.car_req(car),.anim_req(anim),.param_up_req(up),.param_dn_req(dn),.poetry_req(),.timer_req(timer),.test_timer_req(testtimer),.auto_brightness_req(als),.param_obj_req(obj));
 task press;input [7:0] cc;begin @(negedge clk);cmd=cc;valid=1;@(posedge clk);#1;end endtask
 task release_key;begin @(negedge clk);valid=0;repeat(1005)@(negedge clk);end endtask
 task no_leak;begin if(av||tone||reset_req||car||anim||up||dn||obj||als||timer||testtimer||vol)$fatal(1,"help input leak cmd=%h",cmd);end endtask
 integer i;reg [7:0] keys[0:14];
 initial begin
  keys[0]=8'h08;keys[1]=8'h5a;keys[2]=8'h1c;keys[3]=8'h0d;keys[4]=8'h47;keys[5]=8'h45;keys[6]=8'h18;keys[7]=8'h52;keys[8]=8'h40;keys[9]=8'h44;keys[10]=8'h07;keys[11]=8'h15;keys[12]=8'h43;keys[13]=8'h09;keys[14]=8'hff;
  #1;rst=0;#20;rst=1;press(8'h46);if(!help_req)$fatal(1,"digit2 open");no_leak;
  help=1;release_key;for(i=0;i<15;i=i+1)begin press(keys[i]);if(help_req)$fatal;no_leak;release_key;end
  press(8'h18);@(negedge clk);valid=0;repeat_key=1;@(posedge clk);#1;no_leak;@(negedge clk);repeat_key=0;release_key;
  press(8'h16);if(!help_req || av)$fatal(1,"star close must not exit underlying scene");no_leak;release_key;
  press(8'h46);if(!help_req)$fatal;@(negedge clk);valid=0;@(negedge clk);valid=1;@(posedge clk);#1;if(help_req)$fatal(1,"duplicate digit2");release_key;
  press(8'h19);if(!reset_req)$fatal(1,"global reset lost");release_key;
  help=0;press(8'h0d);if(!anim)$fatal(1,"hash did not restore");release_key;
  addr=8'h01;press(8'h46);if(help_req)$fatal(1,"wrong address accepted");
  $display("REMOTE_HELP_KEYS PASS fresh/repeat, all modal keys, reset, restore, address");$finish;
 end
endmodule
