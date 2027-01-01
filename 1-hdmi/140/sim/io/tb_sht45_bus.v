`timescale 1ns/1ps
module tb_sht45_bus #(parameter Q=8);
 reg clk=0,rst_n=0;always #10 clk=~clk;
 tri1 scl,sda;
 reg slave_low=0,force_scl=0,force_sda=0,nack=0;
 assign scl=force_scl?1'b0:1'bz;
 assign sda=(slave_low || force_sda)?1'b0:1'bz;
 wire valid,sample,neg;wire [15:0] exported_raw,exported_filtered,tbcd,hbcd;wire [3:0] error;
 sht45_reader #(.QUARTER(Q),.POLL(256),.CONVERT(500),.WATCH_TICKS(2000)) dut(
 .clk(clk),.rst_n(rst_n),.scl(scl),.sda(sda),.valid(valid),.sample(sample),
 .raw_t(exported_raw),.raw_h(exported_filtered),.error(error),.temp_bcd(tbcd),.hum_bcd(hbcd),.temp_negative(neg));
 // Independent bus-edge slave: little-endian register protocol, ACK/NACK.
 integer st=3,bits=0,idx=0,ack_phase=0,next_st=0,tx_half=0;
 reg [7:0] incoming=0,txbyte=0,conf_low=0,pointer=0;
 reg [15:0] temp_word=16'h6666,humidity_word=16'h8080;
 reg corrupt_t=0,corrupt_h=0;realtime measure_at=0;
 function [7:0] crc_word;input [15:0] word_in;integer k;reg [7:0] c;
 begin c=8'hFF;for(k=15;k>=0;k=k-1)begin
  if(c[7]^word_in[k])c=(c<<1)^8'h31;else c=c<<1;
 end crc_word=c;end endfunction
 function [7:0] data_byte;input integer n;
 begin case(n)
  0:data_byte=temp_word[15:8];1:data_byte=temp_word[7:0];2:data_byte=crc_word(temp_word)^corrupt_t;
  3:data_byte=humidity_word[15:8];4:data_byte=humidity_word[7:0];5:data_byte=crc_word(humidity_word)^corrupt_h;
  default:data_byte=0;
 endcase end endfunction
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
     if(incoming!=8'h88 && incoming!=8'h89)ack_low=0;
     if(incoming==8'h89)begin
      if($realtime-measure_at<10000)$fatal(1,"conversion wait missing");
      next_st=2;tx_half=0;txbyte=data_byte(0);
     end
    end else if(idx==1)begin
     if(incoming!=8'hFD)$fatal(1,"wrong SHT command %h",incoming);
     configs=configs+1;measure_at=$realtime;
    end
    if(!ack_low)next_st=3;
    st=1;ack_phase=0;
   end
  end else if(st==1 && ack_phase==1)ack_phase=2;
  else if(st==2)bits=bits+1;
  else if(st==4)begin
   if((tx_half<5 && sda!==0) || (tx_half==5 && sda!==1))$fatal(1,"bad master ACK/NACK");
   if(tx_half==5)begin next_st=3;reads=reads+1;end
   else begin tx_half=tx_half+1;txbyte=data_byte(tx_half);next_st=2;end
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

 integer good=0,bad=0;reg [15:0] held_t=0,held_h=0;
 always @(posedge clk)begin #1;if(sample)begin samples=samples+1;
  if(valid)begin
   if(exported_raw!==temp_word || exported_filtered!==humidity_word)$fatal(1,"SHT endian mismatch");
   good=good+1;held_t=exported_raw;held_h=exported_filtered;
  end else begin
   bad=bad+1;if(exported_raw!==held_t || exported_filtered!==held_h)$fatal(1,"failed sample changed committed raw");
  end
 end end
 task wait_good;input integer n;integer goal;begin goal=good+n;wait(good>=goal);@(negedge clk);end endtask
 initial begin
  if(crc_word(16'hBEEF)!==8'h92)$fatal(1,"CRC reference vector");
  repeat(4)@(negedge clk);rst_n=1;
  wait_good(2);if(!valid || configs<2)$fatal(1,"initial samples");
  temp_word=16'h0000;humidity_word=16'hFFFF;wait_good(2);
  if(tbcd!==16'h0450 || hbcd!==16'h1000 || !neg)$fatal(1,"endpoint display");
  corrupt_t=1;wait(!valid);if(error!=2)$fatal(1,"temperature CRC code");@(negedge clk);corrupt_t=0;wait_good(2);
  corrupt_h=1;wait(!valid);if(error!=2)$fatal(1,"humidity CRC code");@(negedge clk);corrupt_h=0;wait_good(2);
  nack=1;wait(!valid);if(error!=1)$fatal(1,"NACK code");@(negedge clk);nack=0;wait_good(2);
  check_timing=0;force_scl=1;wait(!valid);repeat(8)@(negedge clk);force_scl=0;wait_good(2);
  force_sda=1;wait(!valid);repeat(8)@(negedge clk);force_sda=0;wait_good(2);
  check_timing=1;wait(dut.state==13);@(negedge clk);force_scl=1;
  repeat(50)@(negedge clk);force_scl=0;wait_good(2);
  check_timing=0;wait(dut.state==3);@(negedge clk);rst_n=0;slave_low=0;held_t=0;held_h=0;
  repeat(4)@(negedge clk);rst_n=1;wait_good(2);
  $display("SHT45_BUS_PASS configs=%0d reads=%0d good=%0d bad=%0d timing_checks=%0d",configs,reads,good,bad,timing_checks);$finish;
 end
 initial begin #100000000;$fatal(1,"SHT timeout state=%0d",dut.state);end
endmodule
