`timescale 1ns/1ps
module tb_menu_gate_equivalence;
reg clk=0;always #5 clk=~clk;
reg rst=1,request=0;reg [7:0] row=0;reg [3:0] mask=7;
reg [1:0] b0=0,b1=1,b2=2;
reg ack=0,finish=0,valid=0;reg [31:0] data=0;
wire da,db,ba,bb,ra,rb,wa,wb;wire [20:0] aa,ab;wire [1:0] ta,tb;
wire [10:0] ca,cb;wire [23:0] qa,qb;
three_menu_fetch a(.clk(clk),.rst(rst),.request_toggle(request),.request_row(row),.valid_mask(mask),.bank0(b0),.bank1(b1),.bank2(b2),
 .done_toggle(da),.busy(ba),.shared_req(ra),.shared_addr(aa),.shared_ack(ack),.shared_finish(finish),.rd_valid(valid),.rd_data(data),
 .cache_we(wa),.cache_tile(ta),.cache_addr(ca),.cache_data(qa));
three_menu_fetch_parent b(.clk(clk),.rst(rst),.request_toggle(request),.request_row(row),.valid_mask(mask),.bank0(b0),.bank1(b1),.bank2(b2),
 .done_toggle(db),.busy(bb),.shared_req(rb),.shared_addr(ab),.shared_ack(ack),.shared_finish(finish),.rd_valid(valid),.rd_data(data),
 .cache_we(wb),.cache_tile(tb),.cache_addr(cb),.cache_data(qb));
integer i,count=0,errors=0,writes=0,cycles=0;reg streaming=0;
always @(negedge clk)begin
 if(!rst)begin
  cycles=cycles+1;
  if({da,ba,ra,aa,wa,ta,ca,qa}!=={db,bb,rb,ab,wb,tb,cb,qb})begin errors=errors+1;if(errors<4)$display("FAIL menu cycle=%0d",cycles);end
  if(wa)writes=writes+1;
  if(a.state==4 && a.column<240 && a.absolute_sample[10])$fatal(1,"unreachable absolute target bit");
 end
end
// Independent memory stream model; varying stalls and completion lag.
always @(negedge clk)begin
 ack=0;finish=0;valid=0;
 if(rst)begin streaming=0;count=0;end
 else if(!streaming && ra)begin ack=1;streaming=1;count=0;end
 else if(streaming)begin
  if(count==1024)begin finish=1;streaming=0;end
  else if(cycles%7!=0)begin valid=1;data={8'h55,count[23:0]};count=count+1;end
 end
end
initial begin
 repeat(4)@(negedge clk);rst=0;
 for(i=0;i<200;i=i+1)begin
  repeat(4)@(posedge clk);row=i%180;mask=(i%11==0)?4'b0101:4'b0111;request=~request;
  wait(da==request);repeat(4)@(posedge clk);
 end
 if(errors==0 && writes>100000)$display("MENU_GATE_EQ_PASS cycles=%0d writes=%0d rows=200",cycles,writes);
 else $fatal(1,"MENU_GATE_EQ_FAIL %0d %0d",errors,writes);$finish;
end
initial begin #20000000;$fatal(1,"menu timeout");end
endmodule
