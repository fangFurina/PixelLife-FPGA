module hdmi_audio_info_frame(output wire[23:0]header,output wire[55:0]sub0,output wire[55:0]sub1,output wire[55:0]sub2,output wire[55:0]sub3);
 wire[7:0] b1=8'h01,b2=0,b3=0,b4=0,b5=0;wire[7:0] sum=8'h0A+8'h01+8'h84+b1+b2+b3+b4+b5;wire[7:0] chk=8'd0-sum;
 assign header=24'h0A0184;assign sub0={8'd0,b5,b4,b3,b2,b1,chk};assign sub1=0;assign sub2=0;assign sub3=0;
endmodule
