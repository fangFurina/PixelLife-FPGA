`timescale 1ns/1ps
// 86-a1-04: 写桥长度边界实证(外审五轮: 512768→513024 的改动必要性须按真实
// 桥行为结账)。直驱 frame_read_write(THUMBNAIL=1, 其覆写 BURST_SIZE=256),
// 甩开装载器合同, 单变量只留 write_len:
//   机理(frame_fifo_write.v): 尾突发靠 wr_burst_finish=(burst_cnt>=BURST_SIZE)
//   收尾, 而 App_wr_en 门控 (burst_cnt+write_cnt+we<write_len_latch) 使尾突发
//   只推余数个字 → 余数∈[1,255] 时 burst_cnt 永到不了 256 → S_WRITE_BURST 死
//   锁, finish 永不出现。死锁条件 = LEN mod 256 ∈ [1,255]。
//   EXPECT_DEADLOCK=0: LEN=512768(=256*2002, a1-02 旧值) → 必须正常完成且数据
//     全落 SDRAM(实证: 旧长度本就安全, a1-03 换 513024 非必要; 两值均合法,
//     保留 513024 因其是板验 a1-03 所配)。
//   EXPECT_DEADLOCK=1: LEN=512720(=256*2002+208) → 必须复现死锁: toggle 不翻
//     转、但 208 个尾字已被截断突发推入 SDRAM(wcount==LEN)——"数据全落而完
//     成永不到达"正是无超时装载器会永久悬挂的形态。
module tb_bridge_len_boundary;
    parameter LEN = 20'd512768;
    parameter EXPECT_DEADLOCK = 0;
    reg sc=0,mc=0,rst=1;
    always #10 sc=~sc;
    always #4  mc=~mc;
    reg req_r=0,we_r=0;
    reg [31:0] dat_r=0;
    wire ack_w,wfin,fifo_full,wen;
    wire [20:0] wa; wire [31:0] wd;
    // 完成判据与现行 top.v+装载器同款: mc 域 toggle
    reg dt=0;
    always @(posedge mc) if(rst) dt<=0; else if(wfin) dt<=~dt;
    reg ds1=0,ds2=0,dt0=0;
    always @(posedge sc) begin ds1<=dt;ds2<=ds1;end
    frame_read_write #(.THUMBNAIL(1)) bridge(.rst(rst),.mem_clk(mc),
      .Sdr_init_done(1'b1),.Sdr_init_ref_vld(1'b0),.Sdr_busy(1'b0),
      .App_rd_en(),.App_rd_addr(),.Sdr_rd_en(1'b0),.Sdr_rd_dout(32'd0),
      .read_clk(sc),.read_req(1'b0),.read_req_ack(),.read_finish(),
      .read_addr_0(21'd0),.read_addr_1(21'd480000),.read_addr_2(21'd960000),
      .read_addr_3(21'd0),.read_addr_index(2'd0),.read_len(21'd480000),
      .read_en(1'b0),.read_data(),
      .App_wr_en(wen),.App_wr_addr(wa),.App_wr_din(wd),.App_wr_dm(),
      .write_clk(sc),.write_req(req_r),.write_req_ack(ack_w),.write_finish(wfin),
      .write_addr_0(21'd0),.write_addr_1(21'd480000),.write_addr_2(21'd960000),
      .write_addr_3(21'd1440000),.write_addr_index(2'd3),
      .write_len({1'b0,LEN}),
      .write_en(we_r),.write_data(dat_r),
      .thumb_mode(1'b0),.thumb_busy(1'b0),.thumb_req(1'b0),
      .thumb_addr(21'd0),.thumb_grant(),.thumb_ack(),.thumb_finish(),.thumb_data_valid(),
      .write_fifo_full(fifo_full));
    reg [31:0] mem [0:2097151];
    integer wcount=0;
    always @(posedge mc) if(wen) begin
        mem[wa]<=wd;
        if(wa>=1440000) wcount=wcount+1;
        else $fatal(1,"FAIL write outside bank3 addr=%0d",wa);
    end
    // DBG=1: 打印收尾阶段桥内部状态(理解真实尾突发行为用, 证据判据不依赖)
    parameter DBG = 0;
    always @(posedge mc) if(DBG && wcount>=LEN-300)
        $display("DBG t=%0t st=%0d bc=%0d wc=%0d rdu=%0d wen=%b fin=%b",
                 $time, bridge.frame_fifo_write_m0.state,
                 bridge.frame_fifo_write_m0.burst_cnt,
                 bridge.frame_fifo_write_m0.write_cnt,
                 bridge.frame_fifo_write_m0.rdusedw, wen, wfin);
    integer i,pushed=0;
    initial begin
        repeat(5)@(negedge sc);rst=0;
        repeat(4)@(negedge sc);
        // 受理: req 电平→ack→撤销
        req_r=1;
        wait(ack_w);@(negedge sc);req_r=0;
        repeat(4)@(negedge sc);
        while(pushed<LEN)begin
            @(negedge sc);
            if(!fifo_full)begin we_r=1;dat_r=32'hA500_0000+pushed;pushed=pushed+1;end
            else we_r=0;
            @(negedge sc);we_r=0;      // 越过一个 posedge 采样
        end
        dt0=ds2;                        // 记基线(等待窗从此起算)
        i=0;
        while(ds2==dt0 && i<250000)begin @(posedge sc);i=i+1;end
        if(!EXPECT_DEADLOCK)begin
            if(ds2==dt0)$fatal(1,"FAIL LEN=%0d no finish toggle in window",LEN);
            if(wcount!==LEN)$fatal(1,"FAIL LEN=%0d wcount=%0d",LEN,wcount);
            for(i=0;i<LEN;i=i+1)
                if(mem[1440000+i]!==32'hA500_0000+i)
                    $fatal(1,"FAIL data n=%0d got=%h",i,mem[1440000+i]);
            $display("LEN_OK %0d (mod256=%0d completes, all words in SDRAM)",LEN,LEN%256);
        end else begin
            if(ds2!=dt0)$fatal(1,"FAIL LEN=%0d finish seen -- deadlock theory wrong",LEN);
            if(wcount!==LEN)
                $fatal(1,"FAIL dead wcount=%0d exp=%0d (tail words must already be through)",wcount,LEN);
            $display("DEADLOCK_REPRO %0d (mod256=%0d) data_all_through=%0d, finish never asserts",
                     LEN,LEN%256,wcount);
        end
        $finish;
    end
    initial begin #20000000000.0;$fatal(1,"TIMEOUT len=%0d pushed=%0d wcount=%0d",LEN,pushed,wcount);end
endmodule
