`timescale 1ns/1ps
module tb_th_cdc;
 reg clk=0,video_clk=0,rst_sys_n=0,rst_pix_n=0,vs=0;
 always #10 clk=~clk;always #12.5 video_clk=~video_clk;
 reg th_valid=0,th_negative=0,th_sample=0;reg [15:0] th_temp_bcd=0,th_hum_bcd=0;
// Source payload is held until acknowledgement; pixel commit is frame atomic.
wire [33:0] th_desired={th_valid,th_negative,th_temp_bcd,th_hum_bcd};
reg [33:0] th_payload,th_applied;
reg th_req,th_ack,th_ack1,th_ack2,th_req1,th_req2,th_seen,th_vs,th_pending;
always @(posedge clk or negedge rst_sys_n)begin
 if(!rst_sys_n)begin th_payload<=0;th_req<=0;th_ack1<=0;th_ack2<=0;th_pending<=0;end
 else begin th_ack1<=th_ack;th_ack2<=th_ack1;
  if(th_sample)th_pending<=1;
  if(th_req==th_ack2 && (th_pending || th_sample))begin
   th_payload<=th_desired;th_req<=~th_req;th_pending<=0;
  end
 end
end
always @(posedge video_clk or negedge rst_pix_n)begin
 if(!rst_pix_n)begin th_req1<=0;th_req2<=0;th_seen<=0;th_ack<=0;th_applied<=0;th_vs<=0;end
 else begin th_req1<=th_req;th_req2<=th_req1;th_vs<=vs;
  if(vs && !th_vs && th_req2!=th_seen)begin th_applied<=th_payload;th_seen<=th_req2;th_ack<=th_req2;end
 end
end
 integer k,n=0,commits=0;reg oldreq=0,oldvs=0;reg [33:0] held=0,previous=0,expected;
 reg frameedge,ackold;
 always @(posedge clk)begin expected=th_desired;ackold=th_ack2;#1;
  if(!rst_sys_n)begin held=0;oldreq=0;end
  else if(th_req!=oldreq)begin
   if(ackold!=oldreq || th_payload!==expected)$fatal(1,"bad request / torn payload");
   held=th_payload;oldreq=th_req;
  end else if(th_payload!==held)$fatal(1,"payload changed while held");
 end
 always @(posedge video_clk)begin frameedge=vs && !oldvs;oldvs=vs;#1;
  if(!rst_pix_n)begin previous=0;oldvs=0;end
  else if(previous!==th_applied)begin
   if(!frameedge || th_applied!==held)$fatal(1,"torn or non-frame commit");
   previous=th_applied;commits=commits+1;
  end
 end
 always @(negedge video_clk)if(rst_pix_n)begin n=n+1;vs=(n%23==0);end
 initial begin repeat(4)@(negedge clk);rst_sys_n=1;rst_pix_n=1;
  for(k=0;k<1000;k=k+1)begin @(negedge clk);th_sample=(k%3==0);
   if(th_sample)begin th_valid=k%2;th_negative=k%3;th_temp_bcd=k;th_hum_bcd=1000-k;end end
  @(negedge clk);th_sample=0;repeat(100)@(negedge clk);rst_sys_n=0;rst_pix_n=0;
  repeat(4)@(negedge clk);rst_sys_n=1;rst_pix_n=1;
  for(k=0;k<1000;k=k+1)begin @(negedge clk);th_sample=(k%3==0);
   if(th_sample)begin th_valid=1;th_negative=0;th_temp_bcd=1000-k;th_hum_bcd=k;end end
  @(negedge clk);th_sample=0;repeat(100)@(negedge clk);
  if(commits<20)$fatal(1,"CDC test coverage");
  $display("TH_CDC_PASS commits=%0d frame_atomic held_bundle rapid_updates reset",commits);$finish;
 end
endmodule
