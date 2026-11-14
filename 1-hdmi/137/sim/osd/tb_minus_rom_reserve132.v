`timescale 1ns/1ps
module tb_minus_rom_reserve132;
reg clk=0;always #5 clk=~clk;
reg decode=1,on=0;reg [8:0] addr=0;reg [11:0] helpaddr=0;reg [7:0] code=0;reg [6:0] paladdr=0;
wire [15:0] title,spill,pcm;wire [23:0] art;
boot_v17_palette #(.FLIP_ENABLE(1),.HELP_FONT(1)) dut(.clk(clk),.addr(paladdr),.decode(decode),.code(code),.pcm(pcm),.data(art),.title_addr(addr),.title_word(title),.help_font_active(on),.help_font_addr(helpaddr),.help_font_word(spill));
reg [15:0] gold[0:2047],help_gold[0:1171];reg mask[0:511];integer i,blank=0;
initial begin
 $readmemh("palette_expected.hex",gold);$readmemh("help_spill_expected.hex",help_gold);$readmemh("blank_mask.hex",mask);
 #120;
 for(i=0;i<512;i=i+1)begin
  @(negedge clk);addr=i;code=i;@(posedge clk);#1;
  if(title!==gold[512+i])$fatal(1,"logical title changed addr=%0d got=%h want=%h",i,title,gold[512+i]);
  if(mask[i])begin blank=blank+1;if(spill!==0)$fatal(1,"minus blank physically occupied addr=%0d raw=%h",i,spill);end
  if(pcm!==gold[256+i%256])$fatal(1,"PCM changed");
 end
 on=1;
 for(i=0;i<1172;i=i+1)begin
  @(negedge clk);helpaddr=i;code=i;@(posedge clk);#1;
  if(spill!==help_gold[i])$fatal(1,"help spill changed idx=%0d got=%h want=%h",i,spill,help_gold[i]);
  if(pcm!==gold[256+i%256])$fatal(1,"help ownership corrupts PCM");
 end
 on=0;decode=0;
 for(i=0;i<128;i=i+1)begin
  @(negedge clk);paladdr=i;@(posedge clk);#1;
  if(art!=={gold[1024+i][7:0],gold[i]})$fatal(1,"intro palette changed idx=%0d",i);
 end
 if(blank!=42)$fatal(1,"wrong blank word count");
 $display("MINUS_ROM_RESERVE132 PASS reserved_blank=42 title=512 help=1172 intro_palette=128 concurrent_PCM=1684");$finish;
end
endmodule
