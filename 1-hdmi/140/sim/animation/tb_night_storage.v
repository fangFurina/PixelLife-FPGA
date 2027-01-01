`timescale 1ns/1ps
module tb_night_storage;
  parameter MEDIA_THEME_SWAP12=0;
  parameter USE_RAW_NIGHT_FILE=0;
  reg sc=0,mc=0,pc=0,rst=1;
  always #10 sc=~sc;
  always #4 mc=~mc;
  always #12.5 pc=~pc;
  reg command=0,play=0,track_load=0;
  wire [3:0] images,imgmask,audmask;
  wire [2:0] wavs;
  wire scan,busy,cache,areq,awe,full;
  wire [3:0] ast;
  wire [7:0] ae;
  wire [19:0] words;
  wire [31:0] adata,pcm;
  wire pcm_we;
  wire [1:0] b0,b1,b2,s0,s1,s2;
  wire [2:0] bt0,bt1,bt2;
  // Fragmented fixture discovers raw T1 first (physical bank0). Its semantic
  // scene comes from the real BMP catalog, exactly as theme_player consumes it.
  wire [2:0] selected_scene = USE_RAW_NIGHT_FILE ? bt0 :
      b2==0 ? bt0 : b2==1 ? bt1 : bt2;
  wire ack,finish,wen,ren;
  wire [20:0] wa,ra;
  wire [31:0] wd;
  reg at=0,as1=0,as2=0,ds1=0,ds2=0;
  always @(posedge mc)if(rst)at<=0;else if(finish)at<=~at;
  always @(posedge sc)if(rst)begin as1<=0;as2<=0;ds1<=0;ds2<=0;end
    else begin as1<=ack;as2<=as1;ds1<=at;ds2<=ds1;end
  sd_card_bmp #(.FOUR_BANK(1),.BANK_COUNT(3),.COMPACT_TABLE(1),.NIGHT_LOAD(1),.MEDIA_THEME_SWAP12(MEDIA_THEME_SWAP12)) dut(
    .clk(sc),.rst(rst),.next_req(1'b0),.reload_req(1'b0),.write_req_ack(1'b0),.SD_MISO(1'b0),
    .image_count(images),.wav_count(wavs),.wav_scan_done(scan),
    .aud_mode_audio(1'b0),.aud_play_toggle(1'b0),.aud_track_next(1'b0), .aud_track_prev(1'b0),.aud_fifo_afull(1'b0),
    .aud_buf_data(pcm),.aud_buf_wr(pcm_we),.bank_load_start(1'b0),.bank_load_index(2'd0),.bank_load_abort(1'b0),
    .theme_img_found(imgmask),.theme_bank0(b0),.theme_bank1(b1),.theme_bank2(b2),.theme_bank3(),
    .bank_theme0(bt0),.bank_theme1(bt1),.bank_theme2(bt2),.bank_theme3(),
    .theme_audio_valid(audmask),.theme_slot0(s0),.theme_slot1(s1),.theme_slot2(s2),.theme_slot3(),
    .theme_play(play),.theme_track(s2),.theme_track_load(track_load),.theme_track_sel_valid(1'b0),.theme_track_sel(2'd0),
    .anim_command_toggle(command),.anim_cancel_toggle(1'b0),.anim_can_start(1'b1),
    .anim_theme(selected_scene[1:0]),.anim_theme_valid(selected_scene<3),.anim_in_menu(1'b0),
    .anim_bridge_ack(as2),.anim_bridge_done(ds2),.anim_fifo_full(full),
    .anim_bridge_req(areq),.anim_bridge_we(awe),.anim_bridge_data(adata),.anim_busy(busy),
    .anim_cache_valid(cache),.anim_state(ast),.anim_error(ae),.anim_words(words));
  frame_read_write bridge(.rst(rst),.mem_clk(mc),.Sdr_init_done(!rst),.Sdr_init_ref_vld(1'b0),.Sdr_busy(1'b0),
    .App_rd_en(ren),.App_rd_addr(ra),.Sdr_rd_en(1'b0),.Sdr_rd_dout(32'd0),
    .read_clk(pc),.read_req(1'b0),.read_req_ack(),.read_finish(),.read_addr_0(21'd0),
    .read_addr_1(21'd480000),.read_addr_2(21'd960000),.read_addr_3(21'd0),.read_addr_index(2'd0),
    .read_len(21'd480000),.read_en(1'b0),.read_data(),.App_wr_en(wen),.App_wr_addr(wa),.App_wr_din(wd),.App_wr_dm(),
    .write_clk(sc),.write_req(areq),.write_req_ack(ack),.write_finish(finish),.write_addr_0(21'd0),
    .write_addr_1(21'd480000),.write_addr_2(21'd960000),.write_addr_3(21'd1440000),.write_addr_index(2'd3),
    .write_len(21'd492032),.write_en(awe),.write_data(adata),.thumb_mode(1'b0),.thumb_busy(1'b0),
    .thumb_req(1'b0),.thumb_addr(21'd0),.thumb_grant(),.thumb_ack(),.thumb_finish(),.thumb_data_valid(),.write_fifo_full(full));
  reg [7:0] card[0:4194303],packet[0:1967647];
  reg cb=0,bv=0;
  reg [7:0] bd=0;
  reg [31:0] sector=0;
  integer bi=0,gap=0,sectors=0,written=0,samples=0;
  wire ending=bi==512;
  initial begin
    $readmemh("night_card_88.hex",card);
    $readmemh("night_packet_88.hex",packet);
    force dut.sd_init_done=!rst;
    force dut.sd_sec_read_data_valid=bv;
    force dut.sd_sec_read_data=bd;
    force dut.sd_sec_read_end=ending;
  end
  always @(posedge sc)begin
    bv<=0;
    if(rst)begin cb<=0;bi<=0;gap<=0;end
    else if(!cb)begin
      bi<=0;
      if(dut.sd_sec_read)begin sector<=dut.sd_sec_read_addr;cb<=1;gap<=0;sectors<=sectors+1;end
    end else if(ending)begin cb<=0;bi<=0;end
    else if(gap==15)begin gap<=0;bd<=card[sector*512+bi];bv<=1;bi<=bi+1;end
    else gap<=gap+1;
    if(dut.fs_busy_w && dut.fs_owner==0)$fatal(1,"FAIL unowned stream");
  end
  reg [31:0] expected;
  always @(posedge mc)if(wen)begin
    if(wa!==21'd1440000+written || wa>=2097152)$fatal(1,"FAIL packet write escaped reserved partition");
    if(written<491912)expected={packet[written*4+3],packet[written*4+2],packet[written*4+1],packet[written*4]};
    else expected=0;
    if(wd!==expected)$fatal(1,"FAIL fragmented packet word=%0d got=%h expected=%h",written,wd,expected);
    written=written+1;
  end
  always @(negedge sc)if(pcm_we)begin
    if(pcm!==(MEDIA_THEME_SWAP12 ? 32'h32002200 : 32'h33002300)+samples)$fatal(1,"FAIL WAV after animation load");
    samples=samples+1;
  end
  initial begin
    repeat(5)@(negedge sc);rst=0;
    // Request before WAV scan has completed: it must wait, not steal the bus.
    wait(images==3);@(negedge sc);command=1;
    if(USE_RAW_NIGHT_FILE && !MEDIA_THEME_SWAP12)begin
      wait(ae==8'h94);repeat(8)@(negedge sc);
      if(cache || words!=0 || written!=0)$fatal(1,"FAIL existing-card refusal did not reproduce");
      $display("NIGHT_PROFILE_REPRO raw_T1_night scene_T1 E=94 words=0");$finish;
    end
    wait(cache);wait(!busy);repeat(10)@(negedge sc);
    if(ae!=0 || words!=492032 || written!=492032 || !scan || wavs!=3 || imgmask!=7 || audmask!=7 ||
       {b0,b1,b2} !== (MEDIA_THEME_SWAP12 ? {2'd2,2'd1,2'd0} : {2'd2,2'd0,2'd1}) ||
       {s0,s1,s2} !== (MEDIA_THEME_SWAP12 ? {2'd1,2'd0,2'd2} : {2'd1,2'd2,2'd0}))
      $fatal(1,"FAIL production storage catalog or load state");
    track_load=1;@(negedge sc);track_load=0;play=1;
    wait(samples>=64);play=0;repeat(20)@(negedge sc);
    $display("NIGHT_STORAGE_PASS fragmented=1 words=492032 image_writes=0 wav_samples=%0d sectors=%0d",samples,sectors);
    if(MEDIA_THEME_SWAP12)$display("NIGHT_PROFILE_PASS raw_T1_media=scene_T2 T2_BIN_unchanged=1");
    $finish;
  end
  initial begin #1500000000;$fatal(1,"TIMEOUT night storage anim=%h err=%h fs_owner=%d",ast,ae,dut.fs_owner);end
endmodule
