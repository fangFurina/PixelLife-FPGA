`timescale 1ns/1ps
module tb_pcm_ui_synth;
reg clk=0,rst=0,a48=0,sel=0,ok=0,cancel=0,fs=0,fo=0;
always #5 clk=~clk;
wire act;wire signed[15:0] l,r;
pcm_ui_synth #(.FOCUS_EN(1)) dut(clk,rst,a48,sel,ok,fs,fo,cancel,act,l,r);
reg[15:0] expected[0:7679];reg[15:0] expected_ok[0:5663];integer i,j,fd,n=0;reg[19:0] held_phase;reg[7:0] held_gain;
task step;begin @(negedge clk);a48=1;#1;@(negedge clk);a48=0;end endtask
task fire_sel;begin @(negedge clk);sel=~sel;repeat(5)@(negedge clk);end endtask
task fire_ok;begin @(negedge clk);ok=~ok;repeat(5)@(negedge clk);end endtask
task full_sel;begin
 if(!act)$fatal(1,"selection event lost");
 for(i=0;i<7680;i=i+1)begin
  @(negedge clk);a48=1;#1;
  if(!act || l!==expected[i] || r!==expected[i])$fatal(1,"selection oracle i=%0d got=%0d expected=%0d",i,l,$signed(expected[i]));
  n=n+1;
  @(negedge clk);a48=0;
 end
 if(act)$fatal(1,"selection did not finish160ms");
end endtask
task full_ok;begin
 for(j=0;j<5664;j=j+1)begin
  @(negedge clk);a48=1;#1;
  if(!act || l!==expected_ok[j] || r!==expected_ok[j])$fatal(1,"confirmation changed j=%0d",j);
  if(j==2400)sel=~sel;
  @(negedge clk);a48=0;
 end
 if(act)$fatal(1,"confirmation duration changed");
end endtask
initial begin
 $readmemh("vectors/ui_synth_sel.hex",expected);$readmemh("vectors/ui_synth_ok.hex",expected_ok);
 repeat(4)@(negedge clk);rst=1;
 for(j=0;j<48000;j=j+1)begin step;if(act)$fatal(1,"idle ghost");end
 fire_sel;full_sel;
 for(j=0;j<57600;j=j+1)step;
 fire_sel;full_sel;
 // A new event while sounding preserves phase and gain, avoiding a hard cut.
 fire_sel;repeat(800)step;held_phase=dut.phase;held_gain=dut.select_gain;
 fire_sel;if(dut.phase!==held_phase || dut.select_gain!==held_gain)$fatal(1,"retrigger hard cut");
 repeat(7680)step;if(act)$fatal(1,"retrigger length");
 // Confirmation takes priority and remains sample-identical to the old synth.
 fire_sel;repeat(400)step;fire_ok;full_ok;
 fire_sel;repeat(100)step;@(negedge clk);cancel=1;repeat(6)@(negedge clk);
 if(act)$fatal(1,"cancel failed");fire_sel;cancel=0;repeat(8)@(negedge clk);if(act)$fatal(1,"stale event after cancel");
 @(negedge clk);fs=~fs;repeat(5)@(negedge clk);full_sel;
 // Simultaneous events retain confirmation priority, including focus events.
 @(negedge clk);sel=~sel;ok=~ok;repeat(5)@(negedge clk);full_ok;
 fire_sel;repeat(400)step;@(negedge clk);rst=0;#1;if(act)$fatal(1,"async reset failed");
 sel=0;ok=0;fs=0;fo=0;repeat(4)@(negedge clk);rst=1;repeat(8)@(negedge clk);if(act)$fatal(1,"reset ghost");
 $display("UI_SYNTH ALL PASS oracle=%0d long_idle repeat continuity confirmation cancel focus priority reset",n);$finish;
end
initial begin #30000000;$fatal(1,"timeout");end
endmodule
