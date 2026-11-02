
`timescale 1ns/1ps
module tb_sht45_fixed;
 reg clk=0,rst_n=0,start=0;always #5 clk=~clk;
 reg [15:0] rt,rh;wire done,negative;wire [15:0] t,h;
 sht45_fixed dut(clk,rst_n,start,rt,rh,done,t,h,negative);
 integer i,et,eh,ta,ha;
 function integer decimal;input [15:0] b;begin decimal=b[15:12]*1000+b[11:8]*100+b[7:4]*10+b[3:0];end endfunction
 initial begin repeat(3)@(negedge clk);rst_n=1;
  for(i=0;i<65536;i=i+1)begin
   @(negedge clk);rt=i;rh=65535-i;start=1;
   @(negedge clk);start=0;wait(done);#1;
   et=((i*1750+32767)/65535)-450;
   eh=(((65535-i)*1250+32767)/65535)-60;if(eh<0)eh=0;if(eh>1000)eh=1000;
   ta=et<0?-et:et;ha=decimal(h);
   if(decimal(t)!=ta || negative!==(et<0) || ha!=eh)$fatal(1,"fixed i=%0d T=%h/%0d H=%h/%0d sign=%b",i,t,et,h,eh,negative);
  end
  $display("SHT45_FIXED_PASS exhaustive=65536 signed rounded clamped BCD");$finish;
 end
 initial begin #100000000;$fatal(1,"fixed timeout");end
endmodule
