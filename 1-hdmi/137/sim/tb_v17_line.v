`timescale 1ns/1ps
module tb_v17_line;
reg clk=0;always #4 clk=~clk;
reg rst=1,start=0,page=0;reg [1:0] prefix=0;
wire [7:0] ca;reg [31:0] cq;reg [31:0] commands[0:255];
wire we,busy,done,error;wire [10:0] wa;wire [6:0] wd;
boot_rle_line dut(clk,rst,start,page,prefix,ca,cq,we,wa,wd,busy,done,error);
always @(posedge clk)cq<=commands[ca];
integer fc,fg,k,j,x,n,cycles,byte0,byte1,byte2,byte3,expected;
initial begin
fc=$fopen("D:/Code/anlu-FPGA/a_code/1-hdmi/108/run_td/108_v17_boot_20261015/line_commands.bin","rb");fg=$fopen("D:/Code/anlu-FPGA/a_code/1-hdmi/108/run_td/108_v17_boot_20261015/line_expected.bin","rb");
if(!fc || !fg)$fatal(1,"vectors missing");
repeat(3)@(negedge clk);rst=0;
for(k=0;k<10318;k=k+1)begin
 for(j=0;j<256;j=j+1)begin
  byte0=$fgetc(fc);byte1=$fgetc(fc);byte2=$fgetc(fc);byte3=$fgetc(fc);
  commands[j]={byte3[7:0],byte2[7:0],byte1[7:0],byte0[7:0]};
 end
 @(negedge clk);prefix=k%4;page=k%2;start=1;
 @(negedge clk);start=0;x=0;cycles=0;
 while(!done && cycles<1800)begin
  if(we)begin expected=$fgetc(fg);
   if(wa!==((k%2)*1024+x) || wd!==expected[6:0])$fatal(1,"row%0d x%0d addr%0d got%0d expected%0d",k,x,wa,wd,expected);
   x=x+1;
  end
  @(negedge clk);cycles=cycles+1;
 end
 if(error || !done || x!=800)$fatal(1,"bad row%0d pixels%0d cycles%0d",k,x,cycles);
 @(negedge clk);
end
// A malformed 801-pixel row must fail, without writing beyond800.
commands[0]={16'h0120,16'h01ff};prefix=0;start=1;
@(negedge clk);start=0;cycles=0;
while(!done && cycles<1800)begin @(negedge clk);cycles=cycles+1;end
if(!error)$fatal(1,"oversize run not rejected");
$display("V17_LINE_PASS rows=10318 pixels=8254400 malformed_rejected=1");$finish;
end
endmodule
