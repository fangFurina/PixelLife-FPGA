`timescale 1ns/1ps
module reminder_scan_probe #(parameter LIMIT=4)(input wire clk,rst,start,output wire done,output wire [2:0] count,output wire [3:0] valid,output wire [31:0] words3);
wire [4:0] addr;reg [127:0] row;reg [2:0] tid;wire req,abort;
reg busy=0,fd=0,fv=0;reg [7:0] byte_data=0,header[0:63];integer pos=0;
always @(posedge clk)begin row<={32'd1092312,32'd2+addr,8'h20,24'h574156,32'd0};tid<=addr;end
initial $readmemh("../run_td/100_completion/header.hex",header);
always @(posedge clk)begin
fd<=0;fv<=0;
if(rst)begin busy<=0;pos<=0;end
else if(abort)begin busy<=0;fd<=1;end
else if(req && !busy)begin busy<=1;pos<=0;end
else if(busy)begin fv<=1;byte_data<=header[pos%64];pos<=pos+1;end
end
wav_scan #(.MAX_TRACKS(LIMIT),.TABLE_SYNC(1)) d(.clk(clk),.rst(rst),.sd_init_done(1'b1),.start(start),.scan_busy(),
.bpb_data_lba(32'd100),.bpb_spc_shift(3'd3),.ws_start(req),.ws_cluster(),.ws_size(),.ws_abort(abort),
.fs_valid(fv),.fs_byte(byte_data),.fs_done(fd),.fs_busy(busy),.tbl_rvalid(1'b1),.tbl_done(1'b1),.tbl_count(5'd4),.tbl_addr(addr),.tbl_rdata(row),.tbl_tid(tid),
.wav_count(count),.t_base0(),.t_base1(),.t_base2(),.t_base3(),.t_words0(),.t_words1(),.t_words2(),.t_words3(words3),.t_skip0(),.t_skip1(),.t_skip2(),.t_skip3(),
.theme_audio_valid(valid),.theme_dup(),.theme_slot0(),.theme_slot1(),.theme_slot2(),.theme_slot3(),.scan_done(done));
endmodule
module tb_reminder_scan;
reg clk=0;always #10 clk=~clk;reg rst=1,start=0;wire da,db;wire [2:0] ca,cb;wire [3:0] va,vb;wire [31:0] wa,wb;
reminder_scan_probe #(.LIMIT(3)) old(.clk(clk),.rst(rst),.start(start),.done(da),.count(ca),.valid(va),.words3(wa));
reminder_scan_probe #(.LIMIT(4)) fixed(.clk(clk),.rst(rst),.start(start),.done(db),.count(cb),.valid(vb),.words3(wb));
initial begin repeat(4)@(negedge clk);rst=0;@(negedge clk);start=1;@(negedge clk);start=0;
wait(da && db);#1;if(ca!=3 || va[3]!=0 || wa!=0)$fatal(1,"failed to reproduce3-track bug");
if(cb!=4 || vb!=15 || wb!=273067)$fatal(1,"reminder not recognized");
$display("REMINDER_SCAN old3=MISSING fixed4=VALID frames273067 PASS");$finish;end
initial begin #100000;$fatal(1,"timeout");end
endmodule
