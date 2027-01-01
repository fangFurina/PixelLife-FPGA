`timescale 1ns/1ps
// 86-a1-04: FULL animation load through the REAL write bridge
// (frame_read_write THUMBNAIL=1) + REAL async FIFOs + behavioural SDRAM.
// THEME=0 morning T0 / THEME=2 night T2 (bit-equivalence control).
// INTERLEAVE=1 adds a BMP-side 512-word burst during the loader's FIND/PROBE
// window (busy=1, owner=0) and verifies bank/len ownership isolation.
// History: T0 first exposed the deterministic write_finish pulse miss
// (bridge S_END = 1 mem_clk level; 2FF level sampling misses certain
// length/phase combinations). 86-a1-04 closes the contract the way the
// shipped top.v does it: wfin toggles a mc-domain flop, the loader 2FF-
// syncs that toggle and releases ONLY on the observed edge (dwell release
// removed; WD watchdog -> E98 instead). STALL=1 wedges the bridge with one
// word stranded (E98 path); STALL=2 wedges it from COPY start (E97 then
// PAD full-stall watchdog retires ownership keeping the root-cause code).
module tb_anim_bridge_real;
    parameter INTERLEAVE = 0;
    parameter THEME = 0;
    parameter STALL = 0;
    reg sc=0,mc=0,rst=1;
    always #10 sc=~sc;
    always #4  mc=~mc;
    reg arm=0,in_menu=0,hold=0;
    wire busy,ready,owner,req,we,fabort,fstart;
    wire fifo_full;
    wire [3:0] status; wire [7:0] error; wire [19:0] count,ww;
    wire [1:0] ctheme;
    wire [31:0] data,cluster,fsize;
    wire [4:0] ta;
    reg fs_busy=0,fs_valid=0,fs_done=0;
    reg [7:0] byte_data=0,fs_error=0;
    wire [31:0] declared = (THEME==0) ? 32'd2050624 : (THEME==1) ? 32'd1884672 : 32'd1967648;
    wire [19:0] burst    = (THEME==0) ? 20'd513024  : (THEME==1) ? 20'd471296 : 20'd492032;
    wire [127:0] row=(ta==0)?{declared,32'd3,8'd0,24'h42494e,32'd0}
                          :{32'd4096,32'd10,8'd0,24'h574156,32'd0};
    wire [2:0] tid=(ta==0)?(THEME==0?3'd0:THEME==1?3'd1:3'd2):3'd7;
    wire wfin; wire ack_w;
    // top.v 同款接线: 1 mem_clk 的 wfin 先在 mc 域翻 toggle, 装载器内部再
    // 2FF 同步。此前本 TB 用"脉冲直采 2FF"(a1-02 旧形态), 只能靠 dwell 兜底
    // 通过——已改真, 本 TB 现在证明的是握手路径本身。
    reg dt=0;
    reg sdr_stall=0;   // STALL 场景: 拉高 Sdr_busy 楔死桥, finish 永不出现
    reg ack_s1=0,ack_s2=0,ds1=0,ds2=0;
    always @(posedge mc) if(rst) dt<=0; else if(wfin) dt<=~dt;
    always @(posedge sc)begin ack_s1<=ack_w;ack_s2<=ack_s1;ds1<=dt;ds2<=ds1;end
    night_package_loader dut(.clk(sc),.rst(rst),.sd_ready(1'b1),
      .can_start(!fs_busy && !hold),.command_toggle(1'b0),.cancel_toggle(1'b0),
      .auto_arm(arm),.transition_busy(1'b0),
      .target_theme(THEME==0?2'd0:THEME==1?2'd1:2'd2),.target_valid(1'b1),.in_menu(in_menu),
      .tbl_addr(ta),.tbl_count(5'd2),.tbl_valid(1'b1),.tbl_row(row),.tbl_theme(tid),
      .fs_start(fstart),.fs_cluster(cluster),.fs_size(fsize),.fs_abort(fabort),
      .fs_busy(fs_busy),.fs_valid(fs_valid),.fs_done(fs_done),.fs_byte(byte_data),.fs_error(fs_error),
      .bridge_req(req),.bridge_we(we),.bridge_data(data),
      .bridge_ack(ack_s2),.bridge_done_toggle(ds2),.fifo_full(fifo_full),
      .busy(busy),.cache_valid(ready),.cache_theme(ctheme),.write_words(ww),
      .bridge_owner(owner),
      .report_state(status),.error(error),.words_written(count));
    // top write mux verbatim (86-a1-03 form: all five signals by owner)
    reg bmp_req=0,bmp_we=0; reg [31:0] bmp_data=0;
    wire sd_req = owner ? req : bmp_req;
    wire sd_we  = owner ? we  : bmp_we;
    wire [31:0] sd_data = owner ? data : bmp_data;
    wire [1:0]  sd_bank = owner ? 2'd3 : 2'd1;
    wire [20:0] sd_len  = owner ? {1'b0,ww} : 21'd512;
    wire wen; wire [20:0] wa; wire [31:0] wd;
    wire rd_en_w; wire [20:0] rd_addr_w;
    frame_read_write #(.THUMBNAIL(1)) bridge(.rst(rst),.mem_clk(mc),
      .Sdr_init_done(1'b1),.Sdr_init_ref_vld(1'b0),.Sdr_busy(sdr_stall),
      .App_rd_en(rd_en_w),.App_rd_addr(rd_addr_w),.Sdr_rd_en(1'b0),.Sdr_rd_dout(32'd0),
      .read_clk(sc),.read_req(1'b0),.read_req_ack(),.read_finish(),
      .read_addr_0(21'd0),.read_addr_1(21'd480000),.read_addr_2(21'd960000),
      .read_addr_3(21'd0),.read_addr_index(2'd0),.read_len(21'd480000),
      .read_en(1'b0),.read_data(),
      .App_wr_en(wen),.App_wr_addr(wa),.App_wr_din(wd),.App_wr_dm(),
      .write_clk(sc),.write_req(sd_req),.write_req_ack(ack_w),.write_finish(wfin),
      .write_addr_0(21'd0),.write_addr_1(21'd480000),.write_addr_2(21'd960000),
      .write_addr_3(21'd1440000),.write_addr_index(sd_bank),
      .write_len(sd_len),
      .write_en(sd_we),.write_data(sd_data),
      .thumb_mode(1'b0),.thumb_busy(1'b0),.thumb_req(1'b0),
      .thumb_addr(21'd0),.thumb_grant(),.thumb_ack(),.thumb_finish(),.thumb_data_valid(),
      .write_fifo_full(fifo_full));
    reg [31:0] mem [0:2097151];
    integer wcount=0,bmp_wcount=0;
    integer thm;
    // STALL 触发见上方 sdr_stall 声明处说明; 此处只放触发时序
    always @(posedge sc) begin
        if(STALL==1 && !rst && count==(burst-1)) sdr_stall<=1; // 最后一字入FIFO 即楔死
        if(STALL==2 && !rst && dut.state==4'd9)  sdr_stall<=1; // COPY 起步即楔死
    end
    // WAIT_DONE 驻留计(sc 周期): 握手放行必须远小于 WD_TIMEOUT(500000)
    integer wd_sc=0;
    always @(posedge sc) if(!rst && dut.state==4'd11) wd_sc=wd_sc+1;
    always @(posedge mc) if(wen) begin
        mem[wa]<=wd;
        if(wa>=1440000) wcount=wcount+1;
        else if(wa>=480000 && wa<960000) bmp_wcount=bmp_wcount+1;
        else $fatal(1,"FAIL write outside bank1/bank3 addr=%0d t=%0t",wa,$time);
    end
    integer pos=0,gap=0,starts=0;
    reg [7:0] pkgt0[0:2050623];
    reg [7:0] pkgt2[0:1967647];
    initial begin
        if(THEME==0)      $readmemh("night_packet_t0_88.hex",pkgt0);
        else if(THEME==1) $readmemh("night_packet_t1_88.hex",pkgt0);
        else              $readmemh("night_packet_88.hex",pkgt2);
    end
    always @(posedge sc)begin
        fs_valid<=0;fs_done<=0;
        if(rst)begin fs_busy<=0;pos<=0;gap<=0;starts<=0;end
        else if(!fs_busy)begin
            if(fstart)begin fs_busy<=1;pos<=0;gap<=0;starts<=starts+1;end
        end else if(pos==declared)begin fs_done<=1;fs_busy<=0;end
        else if(gap==7)begin gap<=0;fs_valid<=1;pos<=pos+1;
            byte_data<=(pos<declared)?(THEME==2?pkgt2[pos]:pkgt0[pos]):8'd0;end
        else gap<=gap+1;
    end
    integer i;
    reg [31:0] expected;
    initial begin
        for(i=0;i<480000;i=i+1) mem[i]=32'hdead0000+i;
        repeat(5)@(negedge sc);rst=0;
        repeat(4)@(negedge sc);
        arm=1;
        wait(busy);
        if(ww!==burst)$fatal(1,"FAIL burst len %0d exp %0d",ww,burst);
        if(INTERLEAVE)begin
            // 保持 can_start=0 至交织事务完成: 桥一次只收一个写事务, 重受理
            // 会 fifo_aclr(设计串行化语义)。真实顶层由 preload/忙闸保证此序。
            wait(dut.state==4'd2);            // FIND 窗(busy=1, owner=0)
            repeat(4)@(negedge sc);
            // request, revoke, then push 512 words WITH full-backpressure
            // (exactly what a real loader does; hard-pushing while full loses
            // words at the FIFO boundary -- the board E=97 mechanism)
            bmp_req=1;
            repeat(4)@(negedge sc);
            bmp_req=0;
            i=0;
            while(i<512)begin
                @(negedge sc);
                if(!fifo_full)begin bmp_we=1;bmp_data=32'hB000_0000+i;i=i+1;end
                else bmp_we=0;
                repeat(2)@(negedge sc);bmp_we=0;   // hold data past the posedge sample
            end
            repeat(20)@(negedge sc);           // let the bridge retire bank1
            hold=0;                            // release the loader
        end else hold=0;
        wait(!busy);repeat(30)@(negedge sc);
        if(STALL==1)begin
            if(error!==8'h98 || ready || owner || dut.state!==4'd0)
                $fatal(1,"FAIL STALL1 expect E98+owner retired: err=%h ready=%b own=%b state=%0d",
                       error,ready,owner,dut.state);
            $display("BRIDGE_REAL_E98 theme=%0d wd_sc=%0d watchdog retire, no publish",THEME,wd_sc);
            $finish;
        end
        if(STALL==2)begin
            if(error!==8'h97 || ready || owner || dut.state!==4'd0)
                $fatal(1,"FAIL STALL2 expect E97 kept + owner retired: err=%h ready=%b own=%b state=%0d",
                       error,ready,owner,dut.state);
            $display("BRIDGE_REAL_E97KEPT theme=%0d wd_sc=%0d PAD full-stall retire",THEME,wd_sc);
            $finish;
        end
        if(!ready||ctheme!==tid[1:0]||error!=0)
            $fatal(1,"FAIL load ready=%b theme=%0d err=%h state=%0d cnt=%0d",
                   ready,ctheme,error,dut.state,count);
        if(count!==burst)$fatal(1,"FAIL word count %0d",count);
        if(wd_sc>=50000)$fatal(1,"FAIL WAIT_DONE lingered %0d sc cycles (handshake not load-bearing)",wd_sc);
        // toggle=S_END=全部字已过 App 口落 SDRAM, 握手放行后无需再等尾排空
        repeat(100)@(negedge sc);
        for(i=0;i<burst;i=i+1)begin
            if(i<declared/4)expected=THEME==2?
                {pkgt2[i*4+3],pkgt2[i*4+2],pkgt2[i*4+1],pkgt2[i*4]}:
                {pkgt0[i*4+3],pkgt0[i*4+2],pkgt0[i*4+1],pkgt0[i*4]};
            else expected=32'd0;
            if(mem[1440000+i]!==expected)
                $fatal(1,"FAIL sdram data n=%0d got=%h exp=%h",i,mem[1440000+i],expected);
        end
        if(INTERLEAVE)begin
            // Ownership routing is the gate here (exact word order through the
            // shared FIFO was already proven by the pure loads above).
            if(bmp_wcount!=512)$fatal(1,"FAIL interleave bmp words %0d",bmp_wcount);
            for(i=0;i<512;i=i+1)
                if(mem[480000+i][31:28]!==4'hB)
                    $fatal(1,"FAIL interleave bank1 foreign data n=%0d got=%h",i,mem[480000+i]);
        end
        thm=THEME;
        $display("BRIDGE_REAL_PASS theme=%0d words=%0d bmp=%0d il=%0d wd_sc=%0d",thm,count,bmp_wcount,INTERLEAVE,wd_sc);
        $finish;
    end
    initial begin #6000000000.0;$fatal(1,"TIMEOUT state=%0d cnt=%0d ww=%0d ff=%b own=%b err=%h",
        dut.state,count,dut.words_written,fifo_full,owner,error);end
endmodule
