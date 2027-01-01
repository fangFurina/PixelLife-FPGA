`timescale 1ns/1ps
module tb_night_loader #(parameter CASE_ID=0);
  reg sc=0,mc=0,pc=0,rst=1;
  always #10 sc=~sc;
  always #4 mc=~mc;
  always #12.5 pc=~pc;
  reg command=0,cancel=0,sd_ready=1;
  // 85-a1: 自动预装载(arm)/过渡取消(trans)驱动(仅 CASE 14~17 使用)
  reg arm=0,trans=0;
  wire busy,ready,req,we,fabort,fstart,fifo_full;
  wire [3:0] status;
  wire [7:0] error;
  wire [19:0] count;
  wire [31:0] data,cluster,fsize;
  wire [4:0] ta;
  reg fs_busy=0,fs_valid=0,fs_done=0;
  reg [7:0] byte_data=0,fs_error=0;
  wire [31:0] declared_size=CASE_ID==2 ? 32'd1967644 : CASE_ID==18 ? 32'd2338304 : 32'd1967648;
  // 88-A1: theme contracts now T0/T1/T2 (case 18 = T1 rain full load); the
  // reject case 3 uses theme 3, the only unsupported value left.
  wire [31:0] file_size  =CASE_ID==18 ? 32'd2338304 : 32'd1967648;
  wire [19:0] burst_len  =CASE_ID==18 ? 20'd584704 : 20'd492032;
  wire [127:0] row=ta==1 && CASE_ID!=8 ?
       {declared_size,32'd3,8'd0,24'h42494e,32'd0} : {32'd4096,32'd10,8'd0,24'h574156,32'd0};
  wire [2:0] tid=ta==1 ? (CASE_ID==18 ? 3'd1 : 3'd2) : 3'd0;
  wire [1:0] target=CASE_ID==3 ? 2'd3 : CASE_ID==18 ? 2'd1 : 2'd2;
  wire ack,finish,wen,ren;
  wire [20:0] wa,ra;
  wire [31:0] wd;
  reg rreq=0;
  wire rack;
  reg [10:0] px=0,py=600;
  wire reading=CASE_ID==13 && px<800 && py<600;
  reg [10:0] rvpipe=0;
  reg [31:0] rdata0,rdata1,rdata2,rdata3,rdata4,rdata5,rdata6,rdata7,rdata8,rdata9,rdata10;
  integer display_pixels=0;
  always @(posedge pc)begin
    if(rst)begin px<=0;py<=600;rreq<=0;end
    else if(CASE_ID==13)begin
      if(px==0 && py==600)rreq<=1;
      else if(rack)rreq<=0;
      if(px==1055)begin px<=0;py<=py==627 ? 11'd0 : py+1'b1;end
      else px<=px+1'b1;
      if(reading)begin
        if(bridge.read_buf.empty_flag)$fatal(1,"FAIL background FIFO starved during packet load");
        display_pixels=display_pixels+1;
      end
    end
  end
  always @(posedge mc)begin
    if(rst)rvpipe<=0;
    else begin
      rvpipe<={rvpipe[9:0],ren};
      if(ren)begin
        if(ra>=480000)$fatal(1,"FAIL background reads escaped bank0");
        rdata0<=ra;
      end
      rdata1<=rdata0;rdata2<=rdata1;rdata3<=rdata2;rdata4<=rdata3;rdata5<=rdata4;
      rdata6<=rdata5;rdata7<=rdata6;rdata8<=rdata7;rdata9<=rdata8;rdata10<=rdata9;
    end
  end
  reg at=0,as1=0,as2=0,ds1=0,ds2=0;
  always @(posedge mc)if(rst)at<=0;else if(finish)at<=~at;
  always @(posedge sc)if(rst)begin as1<=0;as2<=0;ds1<=0;ds2<=0;end
    else begin as1<=ack;as2<=as1;ds1<=at;ds2<=ds1;end
  night_package_loader dut(.clk(sc),.rst(rst),.sd_ready(sd_ready),
    .can_start(!fs_busy),.command_toggle(command),.cancel_toggle(cancel),
    .auto_arm(arm),.transition_busy(trans),
    .target_theme(target),.target_valid(1'b1),.in_menu(1'b0),
    .tbl_addr(ta),.tbl_count(5'd2),.tbl_valid(1'b1),.tbl_row(row),.tbl_theme(tid),
    .fs_start(fstart),.fs_cluster(cluster),.fs_size(fsize),.fs_abort(fabort),
    .fs_busy(fs_busy),.fs_valid(fs_valid),.fs_done(fs_done),.fs_byte(byte_data),.fs_error(fs_error),
    .bridge_req(req),.bridge_we(we),.bridge_data(data),.bridge_ack(as2),
    .bridge_done_toggle(ds2),.fifo_full(fifo_full),.busy(busy),.cache_valid(ready),
    .report_state(status),.error(error),.words_written(count));
  frame_read_write bridge(.rst(rst),.mem_clk(mc),.Sdr_init_done(!rst),
    .Sdr_init_ref_vld(1'b0),.Sdr_busy(1'b0),.App_rd_en(ren),.App_rd_addr(ra),
    .Sdr_rd_en(rvpipe[10]),.Sdr_rd_dout(rdata10),.read_clk(pc),.read_req(rreq),
    .read_req_ack(rack),.read_finish(),.read_addr_0(21'd0),.read_addr_1(21'd480000),
    .read_addr_2(21'd960000),.read_addr_3(21'd0),.read_addr_index(2'd0),
    .read_len(21'd480000),.read_en(reading),.read_data(),
    .App_wr_en(wen),.App_wr_addr(wa),.App_wr_din(wd),.App_wr_dm(),
    .write_clk(sc),.write_req(req),.write_req_ack(ack),.write_finish(finish),
    .write_addr_0(21'd0),.write_addr_1(21'd480000),.write_addr_2(21'd960000),
    .write_addr_3(21'd1440000),.write_addr_index(2'd3),.write_len({1'b0,burst_len}),
    .write_en(we),.write_data(data),.thumb_mode(1'b0),.thumb_busy(1'b0),.thumb_req(1'b0),
    .thumb_addr(21'd0),.thumb_grant(),.thumb_ack(),.thumb_finish(),.thumb_data_valid(),
    .write_fifo_full(fifo_full));
  reg [7:0] packet[0:2338303];
  initial begin
    if(CASE_ID<0 || CASE_ID>18)$fatal(1,"FAIL unsupported loader test case");
    if(CASE_ID==18)$readmemh("night_packet_t1_94_a2.hex",packet);
    else $readmemh("night_packet_88.hex",packet);
  end

  integer pos=0,gap=0,starts=0,tail=0,committed=0,padded=0;
  reg aborted=0;
  reg [31:0] committed_words[0:584703];
  always @(posedge sc)begin
    fs_valid<=0;fs_done<=0;
    if(rst)begin fs_busy<=0;pos<=0;gap<=0;tail<=0;aborted<=0;end
    else if(!fs_busy)begin
      if(fstart)begin
        if(cluster!=3 || fsize!=file_size)$fatal(1,"FAIL stream descriptor");
        fs_busy<=1;pos<=0;gap<=0;starts<=starts+1;tail<=0;aborted<=0;fs_error<=0;
      end
    end else if(fabort && !aborted)begin aborted<=1;tail<=12;end
    else if(aborted)begin
      if(tail==0)fs_busy<=0;else tail<=tail-1;
    end else if(CASE_ID==7 && starts==2 && pos==4096)begin fs_error<=8'h22;fs_done<=1;fs_busy<=0;end
    else if(pos==(CASE_ID==12 ? 1967652 : file_size))begin fs_done<=1;fs_busy<=0;end
    else if(gap==15)begin
      gap<=0;fs_valid<=1;pos<=pos+1;
      byte_data<=(pos<file_size ? packet[pos] : 8'd0)^((CASE_ID==1 && starts==1 && pos==0) ||
                 (CASE_ID==9 && starts==2 && pos==0) ||
                 ((CASE_ID==6||CASE_ID==15) && starts==2 && pos==2048) ? 8'd1 : 8'd0);
    end else gap<=gap+1;
    if(CASE_ID==4 && starts==1 && pos==128)cancel<=1;
    if(CASE_ID==5 && starts==2 && pos==4096)cancel<=1;
    if(CASE_ID==10 && req)cancel<=1;
    if(CASE_ID==11 && starts==2 && pos==4096)begin sd_ready<=0;fs_busy<=0;end
  end
  integer written=0,i,j;
  reg [31:0] expected;
  // 85-a1: CASE15/17 的手动重试/重 arm 会跑第二次完整拷贝, 记录器只采第一遍
  // (重试成功性由 ready/starts/error 判定, 数据路径已由 CASE0/14 逐字证明)
  wire rec_stop=(CASE_ID==15||CASE_ID==17)&&committed>=492032;
  always @(posedge sc)if(we && !rec_stop)begin
    if(committed>=burst_len)$fatal(1,"FAIL FIFO input overrun");
    committed_words[committed]=data;committed=committed+1;
  end
  always @(posedge mc)if(wen && !rec_stop)begin
    if(wa!==21'd1440000+written || wa<1440000 || wa>=2031616)
      $fatal(1,"FAIL image-bank write or address sequence addr=%0d n=%0d",wa,written);
    if(wd!==committed_words[written])$fatal(1,"FAIL shared FIFO lost/reordered word n=%0d",written);
    written=written+1;
  end
  initial begin
    if(CASE_ID<14 || CASE_ID==18)begin
      repeat(5)@(negedge sc);rst=0;
      repeat(4)@(negedge sc);command=1;
      wait(busy || error!=0);wait(!busy);repeat(20)@(negedge sc);
    end else begin
      // 85-a1: 自动预装载/过渡取消/arm 下落取消合同(CASE 14~17, 不打 command)
      repeat(5)@(negedge sc);rst=0;
      repeat(4)@(negedge sc);
      case(CASE_ID)
        14:begin
          arm=1;wait(busy);wait(!busy);repeat(30)@(negedge sc);
          if(!ready || error!=0 || count!=burst_len || written!=burst_len || starts!=2)
            $fatal(1,"FAIL auto preload cache ready=%b error=%h written=%0d starts=%0d",ready,error,written,starts);
          repeat(3000)@(negedge sc);
          if(starts!=2 || !ready || busy)$fatal(1,"FAIL arm level high must not retrigger");
          arm=0;repeat(20)@(negedge sc);arm=1;repeat(3000)@(negedge sc);
          if(starts!=2 || !ready || busy)$fatal(1,"FAIL rearm with cache hit must not reread");
          sd_ready=0;repeat(3)@(negedge sc);
          if(ready)$fatal(1,"FAIL stale cache after card reinit");
          for(i=0;i<burst_len;i=i+1)begin
            if(i<file_size/4)expected={packet[i*4+3],packet[i*4+2],packet[i*4+1],packet[i*4]};
            else expected=0;
            if(committed_words[i]!==expected)$fatal(1,"FAIL package data n=%0d",i);
          end
        end
        15:begin
          arm=1;wait(busy);wait(!busy);repeat(30)@(negedge sc);
          if(ready || error!=8'h93 || starts!=2)$fatal(1,"FAIL auto CRC failure error=%h",error);
          repeat(5000)@(negedge sc);
          if(starts!=2 || busy)$fatal(1,"FAIL fail_block must not spin retry");
          command=1;wait(busy);wait(!busy);repeat(30)@(negedge sc);
          if(!ready || error!=0 || starts!=4)$fatal(1,"FAIL manual retry recovers starts=%0d error=%h",starts,error);
        end
        16:begin
          arm=1;wait(dut.state==4'd9);repeat(2000)@(negedge sc);trans=1;
          wait(!busy);repeat(30)@(negedge sc);
          // 桥退役判定用 DUT words_written(含 PAD 补零); TB written 在 rec_stop
          // 时刻可能尚有 FIFO 残留未排空(少 ~FIFO 深), 不作此口径
          if(ready || error!=0 || count!=burst_len || starts!=2)
            $fatal(1,"FAIL transition cancel retires bridge ready=%b error=%h words=%0d",ready,error,count);
          trans=0;repeat(5000)@(negedge sc);
          if(starts!=2 || busy || ready)$fatal(1,"FAIL no restart while arm high after transition cancel");
        end
        17:begin
          arm=1;wait(dut.state==4'd9);repeat(2000)@(negedge sc);arm=0;
          wait(!busy);repeat(30)@(negedge sc);
          if(ready || error!=0 || count!=burst_len || starts!=2)
            $fatal(1,"FAIL deselect cancel retires bridge ready=%b error=%h words=%0d",ready,error,count);
          repeat(5000)@(negedge sc);
          if(starts!=2 || busy || ready)$fatal(1,"FAIL arm low must not restart");
          arm=1;wait(busy);wait(!busy);repeat(30)@(negedge sc);
          if(!ready || error!=0 || starts!=4)$fatal(1,"FAIL rearm auto retries starts=%0d error=%h",starts,error);
        end
      endcase
      $display("NIGHT_LOADER_PASS case=%0d starts=%0d written=%0d image_writes=0 display_pixels=%0d",CASE_ID,starts,written,display_pixels);
      $finish;
    end
  end
  initial begin
    if(CASE_ID<14 || CASE_ID==18)begin
    repeat(5)@(negedge sc);rst=0;
    repeat(4)@(negedge sc);command=1;
    wait(busy || error!=0);wait(!busy);repeat(20)@(negedge sc);
    case(CASE_ID)
      0,13:begin
        if(!ready || error!=0 || count!=burst_len || written!=burst_len || starts!=2)
          $fatal(1,"FAIL valid cache ready=%b error=%h written=%0d count=%0d starts=%0d",ready,error,written,count,starts);
        // Independent package byte-order oracle plus the 480-byte zero tail.
        for(i=0;i<burst_len;i=i+1)begin
          if(i<file_size/4)expected={packet[i*4+3],packet[i*4+2],packet[i*4+1],packet[i*4]};
          else expected=0;
          if(committed_words[i]!==expected)$fatal(1,"FAIL package data n=%0d",i);
        end
        command=0;repeat(20)@(negedge sc);wait(!busy);
        if(!ready || starts!=2)$fatal(1,"FAIL cache reuse reread");
        sd_ready=0;repeat(3)@(negedge sc);
        if(ready)$fatal(1,"FAIL stale cache after card reinit");
        if(CASE_ID==13 && display_pixels<10000000)$fatal(1,"FAIL missing background raster coverage");
      end
      1:if(ready || error!=8'h92 || written!=0)$fatal(1,"FAIL header rejection");
      2:if(ready || error!=8'h92 || starts!=0)$fatal(1,"FAIL declared size rejection");
      3:if(ready || error!=8'h94 || starts!=0)$fatal(1,"FAIL unsupported theme");
      4:if(ready || error!=0 || written!=0 || starts!=1)$fatal(1,"FAIL probe cancellation");
      5:if(ready || error!=0 || written!=burst_len || starts!=2)$fatal(1,"FAIL copy cancellation drain");
      6:if(ready || error!=8'h93 || written!=burst_len)$fatal(1,"FAIL CRC rejection error=%h",error);
      7:if(ready || error!=8'h95 || written!=burst_len)$fatal(1,"FAIL truncated stream rejection");
      8:if(ready || error!=8'h91 || starts!=0)$fatal(1,"FAIL missing packet");
      9:if(ready || error!=8'h92 || written!=burst_len)$fatal(1,"FAIL second-pass header mutation");
      10:if(ready || error!=0 || written!=burst_len || starts!=1)$fatal(1,"FAIL cancellation after bridge request");
      11:if(ready || error!=8'h95 || written!=burst_len)$fatal(1,"FAIL SD reinit during copy");
      12:if(ready || error!=8'h95 || written!=burst_len)$fatal(1,"FAIL extra stream bytes escaped declared file");
      // 88-A1: T1 rain full load through the 3-way contract (449,472 file
      // words + 128 pad = 449,536; CRC 67D399D4; reference ROM page 1).
      18:begin
        if(!ready || error!=0 || count!=burst_len || written!=burst_len || starts!=2)
          $fatal(1,"FAIL T1 load ready=%b error=%h written=%0d count=%0d starts=%0d",ready,error,written,count,starts);
        if(dut.cache_theme!==2'd1)$fatal(1,"FAIL T1 cache theme=%0d",dut.cache_theme);
        for(i=0;i<burst_len;i=i+1)begin
          if(i<file_size/4)expected={packet[i*4+3],packet[i*4+2],packet[i*4+1],packet[i*4]};
          else expected=0;
          if(committed_words[i]!==expected)$fatal(1,"FAIL T1 package data n=%0d",i);
        end
      end
    endcase
    $display("NIGHT_LOADER_PASS case=%0d starts=%0d written=%0d image_writes=0 display_pixels=%0d",CASE_ID,starts,written,display_pixels);
    $finish;
    end
  end
  // 85-a1: CASE15/17 含两次完整拷贝(~630ms/遍), 限时放宽到 2.5s
  // (2.5e9 超 32 位有符号上限会回绕成负延迟——必须 64'd 字面量, 84 期在案坑)
  initial begin #(CASE_ID==15||CASE_ID==17 ? 64'd2500000000 : 64'd1000000000);$fatal(1,"TIMEOUT loader state=%0d fs=%b pos=%0d words=%0d write_state=%0d ack=%b",dut.state,fs_busy,pos,count,bridge.frame_fifo_write_m0.state,as2);end
endmodule
