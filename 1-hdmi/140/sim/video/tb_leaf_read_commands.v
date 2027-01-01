`timescale 1ns/1ps
module tb_leaf_read_commands;
reg clk=0,rst=1,en=0;
always #4 clk=~clk;
reg [20:0] addr=0;
wire ready,busy,refresh,valid,ras,cas,we;
wire [1:0] ba;
wire [10:0] sa;
tri [31:0] dq;
integer i,j,act=0,reads=0,k,base,physical,expected,mismatches=0;
integer row_bank[0:3];
sdram dut(.Clk(clk),.Clk_sft(~clk),.Rst(rst),
.Sdr_init_done(ready),.Sdr_init_ref_vld(refresh),.Sdr_busy(busy),
.App_wr_en(1'b0),.App_wr_addr(21'd0),.App_wr_dm(4'd0),.App_wr_din(32'd0),
.App_rd_en(en),.App_rd_addr(addr),.Sdr_rd_en(valid),.Sdr_rd_dout(),
.SDRAM_CLK(),.SDR_CKE(),.SDR_RAS(ras),.SDR_CAS(cas),.SDR_WE(we),
.SDR_BA(ba),.SDR_ADDR(sa),.SDR_DM(),.SDR_DQ(dq));
always @(negedge clk) begin
 if({ras,cas,we}==3'b000)$display("MODE_REGISTER value=%h burst_code=%0d",sa,sa[2:0]);
 if(ready && {ras,cas,we}==3'b011)begin act=act+1;row_bank[ba]=sa;end
 if(ready && {ras,cas,we}==3'b101)begin reads=reads+1;
 if(reads<4)$display("READ n=%0d col=%0d bank=%0d app=%0d",reads,sa[7:0],ba,addr);
 // The vendor interface interleaves banks in application address bits 3:2.
 // SDRAM sequential BL4 increments low column bits within its four-word group.
 for(k=0;k<4;k=k+1)begin
 physical=(row_bank[ba]<<10)|((sa[7:2])<<4)|(ba<<2)|((sa[1:0]+k)&3);
 expected=base+(reads-1)*4+k;
 if(physical!=expected)begin
 if(mismatches<6)$display("ADDRESS_MISMATCH output=%0d actual=%0d expected=%0d",(reads-1)*4+k,physical,expected);
 mismatches=mismatches+1;
 end
 end
 end
end
initial begin
repeat(16)@(negedge clk);rst=0;wait(ready);repeat(20)@(negedge clk);
for(j=0;j<3;j=j+1)begin
 wait(!busy&&!refresh);repeat(20)@(negedge clk);
 act=0;reads=0;mismatches=0;
 addr=21'd1493184+j*58;
 base=addr;$display("TEST base=%0d low8=%0d low2=%0d",addr,addr[7:0],addr[1:0]);en=1;
 for(i=0;i<256;i=i+1)begin @(negedge clk);addr=addr+1;end
 en=0;repeat(40)@(negedge clk);
 $display("COUNTS act=%0d read_commands=%0d address_mismatches=%0d",act,reads,mismatches);
end
$finish;
end
initial begin #10000000;$display("TIMEOUT");$finish;end
endmodule
