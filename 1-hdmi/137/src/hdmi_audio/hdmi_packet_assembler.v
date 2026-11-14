module hdmi_packet_assembler(
 input wire clk_pixel,input wire reset,input wire data_island_period,
 input wire[23:0] header,input wire[55:0] sub0,input wire[55:0] sub1,input wire[55:0] sub2,input wire[55:0] sub3,
 output wire[8:0] packet_data,output reg[4:0] counter);
 reg[7:0] parity0,parity1,parity2,parity3,parity4;
 wire[5:0] c2={counter,1'b0},c2p={counter,1'b1};
 wire[63:0] b0={parity0,sub0},b1={parity1,sub1},b2={parity2,sub2},b3={parity3,sub3};
 wire[31:0] b4={parity4,header};
 assign packet_data={b3[c2p],b2[c2p],b1[c2p],b0[c2p],b3[c2],b2[c2],b1[c2],b0[c2],b4[counter]};
 function[7:0] ne;input[7:0]e;input b;begin ne=(e>>1)^((e[0]^b)?8'b10000011:8'd0);end endfunction
 wire[7:0] p0a=ne(parity0,sub0[c2]),p1a=ne(parity1,sub1[c2]),p2a=ne(parity2,sub2[c2]),p3a=ne(parity3,sub3[c2]);
 always @(posedge clk_pixel) begin
  if(reset)begin counter<=0;parity0<=0;parity1<=0;parity2<=0;parity3<=0;parity4<=0;end
  else if(data_island_period)begin
   counter<=counter+1'b1;
   if(counter<28)begin parity0<=ne(p0a,sub0[c2p]);parity1<=ne(p1a,sub1[c2p]);parity2<=ne(p2a,sub2[c2p]);parity3<=ne(p3a,sub3[c2p]);if(counter<24)parity4<=ne(parity4,header[counter]);end
   else if(counter==31)begin parity0<=0;parity1<=0;parity2<=0;parity3<=0;parity4<=0;end
  end else begin counter<=0;parity0<=0;parity1<=0;parity2<=0;parity3<=0;parity4<=0;end
 end
endmodule
