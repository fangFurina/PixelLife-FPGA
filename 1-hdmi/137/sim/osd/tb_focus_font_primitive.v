`timescale 1ns/1ps
module tb_focus_font_primitive;
reg clk=0;always #5 clk=~clk;reg [10:0] addr=0;wire [15:0] glyph;
reg [15:0] expected[0:2047];integer i;
pomodoro_font d(.clk(clk),.addr(addr),.glyph(glyph));
initial begin
$readmemh("../run_td/99_pomodoro/font_words.hex",expected);#200;
for(i=0;i<2048;i=i+1)begin @(negedge clk);addr=i;@(posedge clk);#1;if(glyph!==expected[i])$fatal(1,"BRAM atlas mismatch addr=%0d got=%h expected=%h",i,glyph,expected[i]);end
$display("FOCUS_FONT PRIMITIVE ALL PASS 2048 words");$finish;
end endmodule
