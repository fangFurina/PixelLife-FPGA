`timescale 1ns/1ps
module tb_rain_wav_loop;
parameter LOOP_TEST=1;
localparam N=2700;
reg clk=0;always #5 clk=~clk;
reg rst=1,play=0,bus_ready=1;
wire req,busy,we,eot;wire [31:0] addr,word;
wire [2:0] state,track;wire [31:0] frames;wire [7:0] err;
reg dv=0,ed=0;reg [7:0] byte_data=0;
reg [31:0] fifo[0:511];reg [8:0] wp=0,rp=0;integer used=0,consumed=0;
integer cycles=0,errors=0,headers=0,max_ring=0,eots=0;
wire afull=used>=509;
reg consume_on=0;wire pop=consume_on && used>0 && cycles%37==0;
// Couple the consumed FIFO beats to the real poetry period counter.
pcm_wave_vis #(.RAIN_STYLE(1),.RAIN_LOOP(1),.PCM_FRAMES(N)) poem(
 .clk_pixel(clk),.rst_n(~rst),.samp_strobe(pop),.samp_l(16'sd0),.samp_r(16'sd0),
 .rain_active(play && LOOP_TEST!=0),.poetry_en(play),.poem_sample_valid(pop),.theme_sel(2'd1),.en(1'b0),
 .hs_in(1'b0),.vs_in(1'b0),.de_in(1'b0),.hpos_in(11'd0),.vpos_in(11'd0),.rgb_in(24'd0),
 .hs_out(),.vs_out(),.de_out(),.hpos_out(),.vpos_out(),.rgb_out());
wav_stream_player #(.RAIN_LOOP(1),.WD_CLKS(100000)) dut(
 .clk(clk),.rst(rst),.sd_init_done(1'b1),.bus_ready(bus_ready),.mode_audio(1'b0),.play_toggle(1'b0),
 .track_next(1'b0),.track_prev(1'b0),.theme_play(play),.loop_enable(LOOP_TEST!=0),
 .theme_track(2'd0),.theme_track_load(1'b0),.theme_track_sel_valid(1'b0),.theme_track_sel(2'd0),
 .wav_count(3'd1),.t_base0(32'd100),.t_base1(32'd0),.t_base2(32'd0),.t_base3(32'd0),
 .t_words0(N),.t_words1(32'd0),.t_words2(32'd0),.t_words3(32'd0),
 .t_skip0(9'd78),.t_skip1(9'd0),.t_skip2(9'd0),.t_skip3(9'd0),
 .bpb_data_lba(32'd100),.bpb_fat_lba(32'd1),.bpb_spc_shift(3'd3),
 .aud_busy(busy),.aud_sd_read(req),.aud_sd_addr(addr),.sd_sec_read_data_valid(dv),.sd_sec_read_data(byte_data),.sd_sec_read_end(ed),
 .buf_wr_data(word),.buf_wr_en(we),.fifo_afull(afull),.aud_state(state),.aud_track(track),.aud_frames(frames),.aud_err(err),.aud_eot(eot));
function [31:0] expected;input integer k;begin expected=32'ha5c00000|k;end endfunction
function [7:0] sector_byte;input [31:0] lba;input integer off;integer position,k,b;reg [31:0] v;begin
 sector_byte=0;
 if(lba==1)begin
  k=off/4;b=off%4;v=(k==2)?3:(k==3)?4:32'h0fffffff;sector_byte=v>>(8*b);
 end else if(lba>=100)begin
  position=(lba-100)*512+off-78;
  if(position>=0 && position<N*4)begin k=position/4;b=position%4;v=expected(k);sector_byte=v>>(8*b);end
 end
end endfunction
reg reading=0,wait_drop=0;integer index=0;reg [31:0] lba=0;
always @(negedge clk)begin
 dv=0;ed=0;
 if(rst)begin reading=0;wait_drop=0;index=0;end
 else if(!reading && !wait_drop && req)begin reading=1;lba=addr;index=0;if(addr==100)headers=headers+1;end
 else if(reading && cycles%3==0)begin
  if(index<512)begin dv=1;byte_data=sector_byte(lba,index);index=index+1;end
  else begin ed=1;reading=0;wait_drop=1;end
 end
 if(wait_drop && !req)wait_drop=0;
end
always @(negedge clk) if(!rst && play && LOOP_TEST)
 if(poem.g_wave.poem_frame*1600+poem.g_wave.pcm_phase!=consumed%N)$fatal(1,"audio/poetry loop phase mismatch");
always @(posedge clk)begin
 if(rst)begin wp<=0;rp<=0;used<=0;cycles<=0;consumed<=0;end
 else begin
  cycles<=cycles+1;
  if(we)begin fifo[wp]<=word;wp<=wp+1'b1;end
  if(pop)begin
   if(fifo[rp]!==expected(consumed%N))begin errors=errors+1;if(errors<4)$display("FAIL PCM %0d got=%h expected=%h",consumed,fifo[rp],expected(consumed%N));end
   rp<=rp+1'b1;consumed<=consumed+1;
  end
  case({we,pop})2'b10:used<=used+1;2'b01:used<=used-1;endcase
  if(dut.ring_used>max_ring)max_ring=dut.ring_used;
  if(dut.ring_used>2048 || used>512)$fatal(1,"buffer overflow");
  if(eot)eots=eots+1;
  if(LOOP_TEST && !bus_ready && dut.state==3 && req)$fatal(1,"read started on busy bus");
 end
end
initial begin
 repeat(10)@(negedge clk);rst=0;play=1;
 repeat(30000)@(negedge clk);consume_on=1;
 if(LOOP_TEST)begin
  wait(dut.state==4);@(negedge clk);bus_ready=0;
  repeat(40)@(negedge clk);if(req)errors=errors+1;bus_ready=1;
  wait(consumed>=3*N+20);@(negedge clk);consume_on=0;
  if(headers<4 || eots!=0 || err!=0 || max_ring<1920)errors=errors+1;
 end else begin
  wait(consumed==N);repeat(1000)@(negedge clk);consume_on=0;
  if(headers!=1 || eots!=1 || busy || err!=0)errors=errors+1;
 end
 play=0;repeat(12)@(negedge clk);if(busy || req)errors=errors+1;
 if(errors==0)$display("RAIN_WAV_LOOP_PASS loop=%0d consumed=%0d headers=%0d max_ring=%0d",LOOP_TEST,consumed,headers,max_ring);
 else $fatal(1,"RAIN_WAV_LOOP_FAIL %0d",errors);$finish;
end
initial begin #12000000;$fatal(1,"loop timeout consumed=%0d",consumed);end
endmodule
