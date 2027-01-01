`timescale 1ns/1ps
module tb_veml7700 #(parameter Q=8);
 reg clk=0,rst_n=0;always #10 clk=~clk;
 tri1 scl,sda;
 reg slave_low=0,force_scl=0,force_sda=0,nack=0;
 assign scl=force_scl?1'b0:1'bz;
 assign sda=(slave_low || force_sda)?1'b0:1'bz;
 wire valid,sample;wire [3:0] target;wire [15:0] exported_raw,exported_filtered;reg [15:0] oracle_filter=0;reg oracle_started=0;
 veml7700_reader #(.QUARTER(Q),.POLL(256),.WATCH_TICKS(2000)) dut(.clk(clk),.rst_n(rst_n),.scl(scl),.sda(sda),.valid(valid),.sample(sample),.target(target),.raw_value(exported_raw),.filtered_value(exported_filtered));
 // Independent bus-edge slave: little-endian register protocol, ACK/NACK.
 integer st=3,bits=0,idx=0,ack_phase=0,next_st=0,tx_half=0;
 reg [7:0] incoming=0,txbyte=0,conf_low=0,pointer=0;
 reg [15:0] illumination=0;
 integer configs=0,reads=0,samples=0,starts=0,stops=0;
 reg [9:1] visited=0;
 reg ack_low=0;
 reg check_timing=1;realtime last_rise=0,last_fall=0,last_change=0,last_start=0;
 integer timing_checks=0;
 always @(sda)last_change=$realtime;
 always @(negedge sda)if(scl===1 && rst_n)begin
  if(Q==125 && check_timing && last_rise>0)begin
   if($realtime-last_rise<4700)$fatal(1,"START setup too short");timing_checks=timing_checks+1;
  end
  last_start=$realtime;
 end
 always @(posedge sda)if(scl===1 && rst_n && Q==125 && check_timing && last_rise>0)begin
  if($realtime-last_rise<4000)$fatal(1,"STOP setup too short");timing_checks=timing_checks+1;
 end
 always @(posedge scl)begin
  if(rst_n && Q==125 && check_timing && last_fall>0)begin
   if($realtime-last_fall<4700)$fatal(1,"SCL low too short");
   if($realtime-last_change<250)$fatal(1,"data setup too short");timing_checks=timing_checks+1;
  end
  last_rise=$realtime;
 end
 always @(negedge scl)begin
  if(rst_n && Q==125 && check_timing && last_rise>0)begin
   if($realtime-last_rise<4000)$fatal(1,"SCL high too short");
   if(last_start>last_rise && $realtime-last_start<4000)$fatal(1,"START hold too short");
   timing_checks=timing_checks+1;
  end
  last_fall=$realtime;
 end
 always @(negedge rst_n)begin st=3;slave_low=0;bits=0;end
 always @(negedge sda)if(scl===1'b1 && rst_n)begin
  st=0;bits=0;idx=0;incoming=0;slave_low=0;starts=starts+1;
 end
 always @(posedge sda)if(scl===1'b1 && rst_n)begin st=3;slave_low=0;stops=stops+1;end
 always @(posedge scl)if(rst_n)begin
  if(st==0)begin
   incoming={incoming[6:0],sda};bits=bits+1;
   if(bits==8)begin
    ack_low=!nack;next_st=0;
    if(idx==0)begin
     if(incoming!=8'h20 && incoming!=8'h21)ack_low=0;
     if(incoming==8'h21)begin
      if(pointer!=4)$fatal(1,"wrong read pointer");
      next_st=2;tx_half=0;txbyte=illumination[7:0];
     end
    end else if(idx==1)pointer=incoming;
    else if(idx==2)conf_low=incoming;
    else if(idx==3)begin
     if({incoming,conf_low}!==16'h1000)$fatal(1,"wrong VEML config %h",{incoming,conf_low});
     configs=configs+1;
    end
    if(!ack_low)next_st=3;
    st=1;ack_phase=0;
   end
  end else if(st==1 && ack_phase==1)ack_phase=2;
  else if(st==2)bits=bits+1;
  else if(st==4)begin
   if((!tx_half && sda!==0) || (tx_half && sda!==1))$fatal(1,"bad master ACK/NACK");
   if(tx_half)begin next_st=3;reads=reads+1;end
   else begin tx_half=1;txbyte=illumination[15:8];next_st=2;end
   st=5;
  end
 end
 always @(negedge scl)if(rst_n)begin
  if(st==1)begin
   if(ack_phase==0)begin slave_low=ack_low;ack_phase=1;end
   else if(ack_phase==2)begin
    slave_low=0;st=next_st;idx=idx+1;bits=0;incoming=0;
    if(st==2)slave_low=!txbyte[7];
   end
  end else if(st==2)begin
   if(bits==8)begin slave_low=0;st=4;end
   else slave_low=!txbyte[7-bits];
  end else if(st==5)begin
   st=next_st;bits=0;if(st==2)slave_low=!txbyte[7];else slave_low=0;
  end
 end
 always @(posedge clk)begin #1;if(sample)begin samples=samples+1;
  if(target<1 || target>9)$fatal(1,"automatic range violation");visited[target]=1;
    if(exported_raw!==illumination)$fatal(1,"ALS word byte order %h vs %h",exported_raw,illumination);
  if(!oracle_started)begin oracle_filter=illumination;oracle_started=1;end
  else if(illumination>=oracle_filter)oracle_filter=oracle_filter+((illumination-oracle_filter)/4);
  else oracle_filter=oracle_filter-((oracle_filter-illumination)/4);
  if(exported_filtered!==oracle_filter)$fatal(1,"filtered export mismatch");
 end if(!valid)oracle_started=0;end
 task wait_samples;input integer n;integer goal;begin goal=samples+n;wait(samples>=goal);@(negedge clk);end endtask
 initial begin
  repeat(4)@(negedge clk);rst_n=1;
  wait_samples(3);if(!valid || target!=1 || configs!=1)$fatal(1,"initial dark state");
  illumination=16'd80;wait_samples(24);if(target!=5)$fatal(1,"mid level");
  illumination=16'd900;wait_samples(32);if(target!=9)$fatal(1,"bright level");
  illumination=16'd900;wait_samples(20);if(target!=9)$fatal(1,"hysteresis bright hold");
  illumination=16'd65;wait_samples(40);if(target!=5)$fatal(1,"fall to mid");
  nack=1;wait(!valid);@(negedge clk);nack=0;
  wait_samples(3);if(!valid || configs<2)$fatal(1,"NACK recovery");
  check_timing=0;force_scl=1;wait(!valid);repeat(8)@(negedge clk);force_scl=0;
  wait_samples(3);if(!valid)$fatal(1,"clock stuck recovery");
  force_sda=1;wait(!valid);repeat(8)@(negedge clk);force_sda=0;
  wait_samples(3);if(!valid)$fatal(1,"data stuck recovery");
  // Legal stretch begins while clock is low, shorter than watchdog.
  check_timing=1;wait(dut.state==13);@(negedge clk);force_scl=1;
  repeat(50)@(negedge clk);force_scl=0;wait_samples(2);
  if(!valid)$fatal(1,"short stretch should not invalidate");
  check_timing=0;wait(dut.state==3);@(negedge clk);rst_n=0;force_scl=0;force_sda=0;slave_low=0;
  repeat(4)@(negedge clk);rst_n=1;wait_samples(3);
  if(visited!==9'h1FF)$fatal(1,"not all nine levels visited %h",visited);
  $display("VEML7700_PASS configs=%0d reads=%0d samples=%0d starts=%0d stops=%0d timing_checks=%0d levels=%h",configs,reads,samples,starts,stops,timing_checks,visited);$finish;
 end
 initial begin #1000000000;$fatal(1,"sensor test timeout st=%0d",dut.state);end
endmodule
