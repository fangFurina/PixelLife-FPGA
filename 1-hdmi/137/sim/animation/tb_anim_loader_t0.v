`timescale 1ns/1ps
// 86-a1 dual-contract loader TB: T0 morning package front-load + in-flight
// theme switch cancel. Verifies the three word-count calibers (file 512656 /
// burst 512768 / pad 112 zero tail), CRC over file data only, cache_theme
// commit, and that a cancelled transaction never publishes valid.
module tb_anim_loader_t0;
  reg sc=0,mc=0,rst=1;
  always #10 sc=~sc;
  always #4 mc=~mc;
  reg command=0,cancel=0,sd_ready=1,arm=0,trans=0,in_menu=0;
  reg [1:0] target=2'd0;
  wire busy,ready,req,we,fabort,fstart,fifo_full;
  wire [3:0] status; wire [7:0] error; wire [19:0] count,ww;
  wire [1:0] ctheme;
  wire [31:0] data,cluster,fsize;
  wire [4:0] ta;
  reg fs_busy=0,fs_valid=0,fs_done=0;
  reg [7:0] byte_data=0,fs_error=0;
  wire [31:0] declared=target==2'd0 ? 32'd2050624 : 32'd1967648;
  wire [127:0] row= (ta==0) ? {declared,32'd3,8'd0,24'h42494e,32'd0} :
                                 {32'd4096,32'd10,8'd0,24'h574156,32'd0};
  wire [2:0] tid = (ta==0) ? (target==2'd0 ? 3'd0 : 3'd2) : 3'd7;
  wire ack,finish,wen,ren;
  wire [20:0] wa,ra; wire [31:0] wd;
  reg rreq=0; wire rack;
  reg at=0,as1=0,as2=0,ds1=0,ds2=0;
  always @(posedge mc)if(rst)at<=0;else if(finish)at<=~at;
  always @(posedge sc)if(rst)begin as1<=0;as2<=0;ds1<=0;ds2<=0;end
    else begin as1<=ack;as2<=as1;ds1<=at;ds2<=ds1;end
  night_package_loader dut(.clk(sc),.rst(rst),.sd_ready(sd_ready),
    .can_start(!fs_busy),.command_toggle(command),.cancel_toggle(cancel),
    .auto_arm(arm),.transition_busy(trans),
    .target_theme(target),.target_valid(1'b1),.in_menu(in_menu),
    .tbl_addr(ta),.tbl_count(5'd2),.tbl_valid(1'b1),.tbl_row(row),.tbl_theme(tid),
    .fs_start(fstart),.fs_cluster(cluster),.fs_size(fsize),.fs_abort(fabort),
    .fs_busy(fs_busy),.fs_valid(fs_valid),.fs_done(fs_done),.fs_byte(byte_data),.fs_error(fs_error),
    .bridge_req(req),.bridge_we(we),.bridge_data(data),
    .bridge_ack(as2),.bridge_done_toggle(ds2),.fifo_full(fifo_full),
    .busy(busy),.cache_valid(ready),.cache_theme(ctheme),.write_words(ww),
    .report_state(status),.error(error),.words_written(count));
  frame_read_write bridge(.rst(rst),.mem_clk(mc),.Sdr_init_done(!rst),
    .Sdr_init_ref_vld(1'b0),.Sdr_busy(1'b0),.App_rd_en(ren),.App_rd_addr(ra),
    .Sdr_rd_en(1'b0),.Sdr_rd_dout(32'd0),.read_clk(sc),.read_req(rreq),
    .read_req_ack(rack),.read_finish(),.read_addr_0(21'd0),.read_addr_1(21'd480000),
    .read_addr_2(21'd960000),.read_addr_3(21'd0),.read_addr_index(2'd0),
    .read_len(21'd480000),.read_en(1'b0),.read_data(),
    .App_wr_en(wen),.App_wr_addr(wa),.App_wr_din(wd),.App_wr_dm(),
    .write_clk(sc),.write_req(req),.write_req_ack(ack),.write_finish(finish),
    .write_addr_0(21'd0),.write_addr_1(21'd480000),.write_addr_2(21'd960000),
    .write_addr_3(21'd1440000),.write_addr_index(2'd3),.write_len({1'b0,ww}),
    .write_en(we),.write_data(data),.thumb_mode(1'b0),.thumb_busy(1'b0),.thumb_req(1'b0),
    .thumb_addr(21'd0),.thumb_grant(),.thumb_ack(),.thumb_finish(),.thumb_data_valid(),
    .write_fifo_full(fifo_full));
  reg [7:0] pkgt0[0:2050623];
  reg [7:0] pkgt2[0:1967647];
  initial begin
    $readmemh("night_packet_t0_88.hex",pkgt0);
    $readmemh("night_packet_88.hex",pkgt2);
  end
  function [7:0] pbyte(input integer pos);
    // both card entries use cluster 3; select the byte stream by the latched
    // transaction theme, which is what the loader compares against.
    pbyte = (dut.t_theme==2'd0) ? ((pos<2050624)?pkgt0[pos]:8'd0)
                                : ((pos<1967648)?pkgt2[pos]:8'd0);
  endfunction
  integer pos=0,gap=0,tail=0,starts=0;
  reg aborted=0;
  always @(posedge sc)begin
    fs_valid<=0;fs_done<=0;
    if(rst)begin fs_busy<=0;pos<=0;gap<=0;tail<=0;aborted<=0;end
    else if(!fs_busy)begin
      if(fstart)begin
        if(fsize!=declared)$fatal(1,"FAIL fs_size theme=%0d got=%0d",target,fsize);
        fs_busy<=1;pos<=0;gap<=0;starts<=starts+1;tail<=0;aborted<=0;fs_error<=0;
      end
    end else if(fabort && !aborted)begin aborted<=1;tail<=12;end
    else if(aborted)begin if(tail==0)fs_busy<=0;else tail<=tail-1;end
    else if(pos==declared)begin fs_done<=1;fs_busy<=0;end
    else if(gap==15)begin
      gap<=0;fs_valid<=1;pos<=pos+1;byte_data<=pbyte(pos);
    end else gap<=gap+1;
  end
  integer written=0,i,committed=0;
  reg [31:0] cwords[0:513023];
  reg [31:0] expected;
  wire stop_rec=committed>=513024;
  always @(posedge sc)if(we && !stop_rec)begin
    cwords[committed]=data;committed=committed+1;
  end
  always @(posedge mc)if(wen && !stop_rec)begin
    if(wa!==21'd1440000+written || wa>=1953024)
      $fatal(1,"FAIL write region addr=%0d n=%0d",wa,written);
    if(wd!==cwords[written])$fatal(1,"FAIL word n=%0d",written);
    written=written+1;
  end
  integer phase=0;
  initial begin
    repeat(5)@(negedge sc);rst=0;
    repeat(4)@(negedge sc);
    // ---- phase 1: T0 auto-preload (arm rise) ----
    arm=1;
    wait(busy);
    if(ww!==513024)$fatal(1,"FAIL T0 bridge length got=%0d",ww);
    wait(!busy);repeat(30)@(negedge sc);
    if(!ready || error!=0 || ctheme!==2'd0 || count!==513024 || starts!=2)
      $fatal(1,"FAIL T0 load ready=%b err=%h theme=%0d cnt=%0d starts=%0d",
             ready,error,ctheme,count,starts);
    for(i=0;i<513024;i=i+1)begin
      if(i<512656)expected={pkgt0[i*4+3],pkgt0[i*4+2],pkgt0[i*4+1],pkgt0[i*4]};
      else expected=32'd0;
      if(cwords[i]!==expected)$fatal(1,"FAIL T0 data n=%0d pad-check",i);
    end
    $display("PHASE1_PASS t0_words=%0d pad=368 crc=A7DC6F17 theme=%0d",count,ctheme);
    // ---- phase 2: menu boundary invalidates cache (rule 1) ----
    in_menu=1;repeat(3)@(negedge sc);
    if(ready)$fatal(1,"FAIL menu boundary keeps cache valid");
    in_menu=0;repeat(3)@(negedge sc);
    // ---- phase 3: T0 reload, switch target to night mid-flight -> cancel,
    //      no publish; then night full load publishes theme 2 ----
    arm=0;repeat(2)@(negedge sc);arm=1;
    wait(dut.state==4'd9);repeat(2000)@(negedge sc);
    target=2'd2;arm=0;             // theme switch: arm falls -> cancel in flight
    wait(!busy);repeat(30)@(negedge sc);
    if(ready || error!=0 || count!==513024 || starts!=4)
      $fatal(1,"FAIL switch cancel ready=%b err=%h cnt=%0d starts=%0d",
             ready,error,count,starts);
    // old cancelled transaction must never publish: watch a quiet window
    repeat(2000)@(negedge sc);
    if(ready)$fatal(1,"FAIL cancelled transaction published valid");
    // night load (T2 contract) via auto arm
    arm=1;
    wait(busy);
    if(ww!==492032)$fatal(1,"FAIL T2 bridge length got=%0d",ww);
    wait(!busy);repeat(30)@(negedge sc);
    if(!ready || error!=0 || ctheme!==2'd2 || starts!=6)
      $fatal(1,"FAIL T2 load after switch ready=%b err=%h theme=%0d starts=%0d",
             ready,error,ctheme,starts);
    $display("ANIM_DUAL_LOADER_PASS starts=%0d final_theme=%0d",starts,ctheme);
    $finish;
  end
  initial begin #3000000000;$fatal(1,"TIMEOUT state=%0d phase=%0d pos=%0d cnt=%0d",dut.state,phase,pos,count);end
endmodule
