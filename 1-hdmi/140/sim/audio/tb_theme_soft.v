`timescale 1ns/1ps
module tb_theme_soft;
 reg clk=0,rst=0,tick=0,en=0,run=0,valid=1,mute=0,trig=0;
 reg [1:0] shift=0;reg signed [15:0] l=16384,r=-16384;
 wire ov;wire signed [15:0] ol,orr;
 always #5 clk=~clk;
 sync_fade_gain #(.THEME_SOFT(1),.VOLUME_EN(1),.GAIN_DSP(1),.VOLUME_75(1)) dut(
 .clk_pixel(clk),.rst_n(rst),.soft_enable(en),.soft_run(run),.a48_strobe(tick),
 .volume_shift(shift),.volume_mute(mute),.trig(trig),.in_valid(valid),.in_l(l),.in_r(r),.out_valid(ov),.out_l(ol),.out_r(orr));
 integer n=0,amp=0,sub=0,coef,exl,exr,checks=0;
 task check;input good;begin if(!good)$fatal(1,"THEME_SOFT mismatch n=%0d amp=%0d shift=%0d got=%0d/%0d expected=%0d/%0d",n,amp,shift,ol,orr,exl,exr);end endtask
 task sample;
 begin
  @(negedge clk);tick=1;
  @(posedge clk);
  if(!en)begin amp=0;sub=0;end
  else begin
   sub=sub+1;
   if(sub==32)begin sub=0;if(run && amp<128)amp=amp+1;else if(!run && amp>0)amp=amp-1;end
  end
  #1;
  coef=shift==3 ? amp-(amp/4):amp/(1<<shift);
  exl=mute ? 0:($signed(l)*coef)>>>7;exr=mute ? 0:($signed(r)*coef)>>>7;
  check(ol===exl && orr===exr && ov===valid);checks=checks+1;n=n+1;
  @(negedge clk);tick=0;
 end endtask
 integer i,j;
 initial begin
  #1;rst=0;#20;rst=1;en=1;run=1;
  // Independent sample-count oracle; signed extrema and all four gains.
  for(j=0;j<4;j=j+1)begin
   shift=j;run=1;
   for(i=0;i<4200;i=i+1)begin l=(i*719)%65536;r=~l;sample;end
   check(amp==128);run=0;
   for(i=0;i<4200;i=i+1)begin l=(i*997)%65536;r=~l;sample;end
   check(amp==0);
  end
  run=1;repeat(1400)sample;run=0;repeat(300)sample;run=1;repeat(4200)sample;
  mute=1;repeat(64)sample;mute=0;repeat(64)sample;
  en=0;@(negedge clk);#1;en=1;amp=0;sub=0;repeat(50)sample;
  $display("THEME_SOFT_GAIN PASS checks=%0d",checks);$finish;
 end
 initial begin #10000000;$fatal(1,"timeout");end
endmodule

module tb_theme_tail;
 reg clk=0,rst=0,scene=0,frame=0,cancel=0;wire held;
 always #5 clk=~clk;
 theme_audio_tail dut(.clk(clk),.rst_n(rst),.scene(scene),.frame_tg(frame),.cancel(cancel),.scene_hold(held));
 task step;begin @(negedge clk);frame=~frame;repeat(5)@(negedge clk);end endtask
 integer i;
 initial begin
  #1;rst=0;#20;rst=1;scene=1;repeat(5)@(negedge clk);if(!held)$fatal;
  scene=0;for(i=0;i<6;i=i+1)begin step;if(!held)$fatal(1,"tail too short");end
  step;if(held)$fatal(1,"tail not bounded");
  scene=1;repeat(5)@(negedge clk);scene=0;step;scene=1;step;scene=0;
  for(i=0;i<6;i=i+1)begin step;if(!held)$fatal;end step;if(held)$fatal;
  scene=1;step;scene=0;cancel=1;repeat(3)@(negedge clk);if(held)$fatal(1,"cancel failed");
  cancel=0;step;if(held)$fatal;
  $display("THEME_TAIL PASS seven frames, restart, cancel");$finish;
 end
endmodule
