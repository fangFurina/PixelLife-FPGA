// Equivalent TMDS disparity in units of two; preserve one-cycle output.
module hdmi_tmds_channel #(parameter CN=0)(input wire clk_pixel,input wire[7:0]video_data,input wire[3:0]data_island_data,input wire[1:0]control_data,input wire[2:0]mode,output reg[9:0]tmds);
 reg signed [3:0] balance;
 reg signed [3:0] delta;
 reg [9:0] qout;
 wire [1:0] d01={1'b0,video_data[0]}+{1'b0,video_data[1]};
 wire [1:0] d23={1'b0,video_data[2]}+{1'b0,video_data[3]};
 wire [1:0] d45={1'b0,video_data[4]}+{1'b0,video_data[5]};
 wire [1:0] d67={1'b0,video_data[6]}+{1'b0,video_data[7]};
 wire [2:0] d03={1'b0,d01}+{1'b0,d23};
 wire [2:0] d47={1'b0,d45}+{1'b0,d67};
 wire [3:0] n1d={1'b0,d03}+{1'b0,d47};
 wire use_xnor=n1d>4 || (n1d==4 && !video_data[0]);
 wire [8:0] qm;
 genvar j;
 generate for(j=0;j<8;j=j+1)begin:g_prefix
  if(j%2) assign qm[j]=(^video_data[j:0]) ^ use_xnor;
  else assign qm[j]=^video_data[j:0];
 end endgenerate
 assign qm[8]=!use_xnor;
 wire [1:0] q01={1'b0,qm[0]}+{1'b0,qm[1]};
 wire [1:0] q23={1'b0,qm[2]}+{1'b0,qm[3]};
 wire [1:0] q45={1'b0,qm[4]}+{1'b0,qm[5]};
 wire [1:0] q67={1'b0,qm[6]}+{1'b0,qm[7]};
 wire [2:0] q03={1'b0,q01}+{1'b0,q23};
 wire [2:0] q47={1'b0,q45}+{1'b0,q67};
 wire [3:0] n1q={1'b0,q03}+{1'b0,q47};
 wire signed [3:0] diff=$signed(n1q)-4'sd4;
 always @* begin
  if(balance==0 || n1q==4)begin
   if(qm[8])begin delta=diff;qout={1'b0,1'b1,qm[7:0]};end
   else begin delta=-diff;qout={1'b1,1'b0,~qm[7:0]};end
  end else if((!balance[3] && n1q>4)||(balance[3] && n1q<4))begin
   qout={1'b1,qm[8],~qm[7:0]};delta=-diff+$signed({3'b000,qm[8]});
  end else begin
   qout={1'b0,qm[8],qm[7:0]};delta=diff-$signed({3'b000,!qm[8]});
  end
 end
 reg[9:0]ctrl,terc,vg,dg;
 always @* begin case(control_data)0:ctrl=10'b1101010100;1:ctrl=10'b0010101011;2:ctrl=10'b0101010100;default:ctrl=10'b1010101011;endcase
 case(data_island_data)0:terc=10'b1010011100;1:terc=10'b1001100011;2:terc=10'b1011100100;3:terc=10'b1011100010;4:terc=10'b0101110001;5:terc=10'b0100011110;6:terc=10'b0110001110;7:terc=10'b0100111100;8:terc=10'b1011001100;9:terc=10'b0100111001;10:terc=10'b0110011100;11:terc=10'b1011000110;12:terc=10'b1010001110;13:terc=10'b1001110001;14:terc=10'b0101100011;default:terc=10'b1011000011;endcase
 vg=(CN==1)?10'b0100110011:10'b1011001100;if(CN==0)case(control_data)0:dg=10'b1010001110;1:dg=10'b1001110001;2:dg=10'b0101100011;default:dg=10'b1011000011;endcase else dg=10'b0100110011;end
 always @(posedge clk_pixel)begin if(mode==1)balance<=balance+delta;else balance<=0;case(mode)0:tmds<=ctrl;1:tmds<=qout;2:tmds<=vg;3:tmds<=terc;default:tmds<=dg;endcase end
endmodule
