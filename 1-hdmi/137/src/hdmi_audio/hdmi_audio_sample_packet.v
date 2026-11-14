module hdmi_audio_sample_packet(
 input wire[7:0] frame_counter,
 input wire[23:0] l0,r0,l1,r1,l2,r2,l3,r3,
 output wire[23:0] header,output wire[55:0] sub0,sub1,sub2,sub3);
 // 00xxxxxx and 11xxxxxx share the same sparse status positions.
 wire status_page=frame_counter[7]==frame_counter[6];
 wire sl0=(status_page && (frame_counter[5:0]==6'd2 || frame_counter[5:0]==6'd20 || frame_counter[5:0]==6'd25 || frame_counter[5:0]==6'd33));
 wire sr0=(status_page && (frame_counter[5:0]==6'd2 || frame_counter[5:0]==6'd21 || frame_counter[5:0]==6'd25 || frame_counter[5:0]==6'd33));
 wire z0=(status_page && (frame_counter[5:0]==6'd0));
 wire sl1=(status_page && (frame_counter[5:0]==6'd1 || frame_counter[5:0]==6'd19 || frame_counter[5:0]==6'd24 || frame_counter[5:0]==6'd32));
 wire sr1=(status_page && (frame_counter[5:0]==6'd1 || frame_counter[5:0]==6'd20 || frame_counter[5:0]==6'd24 || frame_counter[5:0]==6'd32));
 wire z1=frame_counter==8'd191;
 wire sl2=(status_page && (frame_counter[5:0]==6'd0 || frame_counter[5:0]==6'd18 || frame_counter[5:0]==6'd23 || frame_counter[5:0]==6'd31));
 wire sr2=(status_page && (frame_counter[5:0]==6'd0 || frame_counter[5:0]==6'd19 || frame_counter[5:0]==6'd23 || frame_counter[5:0]==6'd31));
 wire z2=frame_counter==8'd190;
 wire sl3=(status_page && (frame_counter[5:0]==6'd17 || frame_counter[5:0]==6'd22 || frame_counter[5:0]==6'd30)) || frame_counter==8'd191;
 wire sr3=(status_page && (frame_counter[5:0]==6'd18 || frame_counter[5:0]==6'd22 || frame_counter[5:0]==6'd30)) || frame_counter==8'd191;
 wire z3=frame_counter==8'd189;
 function[55:0] mk;input[23:0]l,r;input sl,sr;reg pl,pr;begin pl=^{sl,l};pr=^{sr,r};mk={{pr,sr,2'b00,pl,sl,2'b00},r,l};end endfunction
 assign header={{z3,z2,z1,z0},8'h00,4'hf,8'h02};
 assign sub0=mk(l0,r0,sl0,sr0);
 assign sub1=mk(l1,r1,sl1,sr1);
 assign sub2=mk(l2,r2,sl2,sr2);
 assign sub3=mk(l3,r3,sl3,sr3);
endmodule
