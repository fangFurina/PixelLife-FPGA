`timescale 1ns/1ps
module tb_poetry_font_native;
reg clk=0;always #5 clk=~clk;
reg [10:0] addr=0;wire [63:0] glyph;reg [63:0] expected[0:2047];
integer i,errors=0;
rain_poetry_font dut(.clk(clk),.addr(addr),.glyph(glyph));
initial begin
 $readmemh("../../_assets/rain_poetry_20261004/glyph_oracle.hex",expected);
 repeat(20)@(negedge clk);
 for(i=0;i<2048;i=i+1)begin
  @(negedge clk);addr=i;@(posedge clk);#1;
  if(glyph!==expected[i])begin errors=errors+1;if(errors<4)$display("FAIL ROM addr=%0d got=%h expected=%h",i,glyph,expected[i]);end
 end
 if(errors==0)$display("POETRY_NATIVE_ROM_PASS rows=2048");else $fatal(1,"POETRY_NATIVE_ROM_FAIL %0d",errors);
 $finish;
end
endmodule
