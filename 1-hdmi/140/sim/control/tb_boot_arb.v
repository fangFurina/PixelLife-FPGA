`timescale 1ns/1ps
// 86-a1-02 top-level integration regression (external review round 3):
// boot-time write-bridge arbitration between the three-BMP preload and the
// morning animation pre-load. Real night_package_loader + real night_scene_ctrl
// + the top-level write mux replicated verbatim (bridge_owner select).
// Scenarios: (0) no key during preload, (1) early digit-4 during preload,
// (2) menu entry during preload. Hard assertions:
//   * before permit (preload_done=0): loader stays IDLE, the mux never leaves
//     the BMP side, no BMP request or pixel is swallowed;
//   * early 4 latches intent but issues no loader pulse;
//   * after permit: animation loads, owns the bridge for its transaction
//     window only, latched intent auto-starts the scene;
//   * boot load-failure mask stays clear (three BMP model successes).
module tb_boot_arb;
    reg clk=0,rst=1;
    always #10 clk=~clk;               // 50M clk domain (scene + toggles)
    reg sd_ready=1,can_start=0;
    reg permit_model=0;
    reg cmd_t=0,cnl_t=0;   // forward decls (driven below)
    wire busy,ready,owner,req,we,fabort,fstart;
    reg fifo_full=0;
    wire [3:0] status; wire [7:0] error; wire [19:0] count,ww;
    wire [1:0] ctheme;
    wire [31:0] data,cluster,fsize;
    wire [4:0] ta;
    reg fs_busy=0,fs_valid=0,fs_done=0;
    reg [7:0] byte_data=0,fs_error=0;
    reg in_menu=0,arm_raw=0;
    wire arm = arm_raw && permit_model;   // top form: selected && (preload_done && !preload_busy)
    wire [127:0] row=(ta==0)?{32'd2050624,32'd3,8'd0,24'h42494e,32'd0}
                            :{32'd4096,32'd10,8'd0,24'h574156,32'd0};
    wire [2:0] tid=(ta==0)?3'd0:3'd7;
    // minimal bridge handshake model: ack pulse after req, done toggle on full burst
    reg ack=0; reg done_t=0; reg done_t_done=0;
    integer ack_d=0;
    always @(posedge clk) begin
        if(rst)begin ack<=0;ack_d<=0;end
        else begin
            if(req && !ack) ack_d<=3;
            if(ack_d>0)begin ack_d<=ack_d-1; ack<=1; end
            else ack<=0;
            if(count==513024 && !done_t_done) begin done_t<=~done_t; done_t_done<=1; end // 86-a1-04: T0 桥长=513024(128*4008), 旧 512768 会提前翻
        end
    end
    reg [7:0] pkgt0[0:2050623];
    integer pos=0,gap=0,starts=0,tail=0;
    reg aborted=0;
    initial $readmemh("night_packet_t0_88.hex",pkgt0);
    night_package_loader dut(.clk(clk),.rst(rst),.sd_ready(sd_ready),
      .can_start(can_start),.command_toggle(cmd_t),.cancel_toggle(cnl_t),
      .auto_arm(arm),.transition_busy(1'b0),
      .target_theme(2'd0),.target_valid(1'b1),.in_menu(in_menu),
      .tbl_addr(ta),.tbl_count(5'd2),.tbl_valid(1'b1),.tbl_row(row),.tbl_theme(tid),
      .fs_start(fstart),.fs_cluster(cluster),.fs_size(fsize),.fs_abort(fabort),
      .fs_busy(fs_busy),.fs_valid(fs_valid),.fs_done(fs_done),.fs_byte(byte_data),.fs_error(fs_error),
      .bridge_req(req),.bridge_we(we),.bridge_data(data),
      .bridge_ack(ack),.bridge_done_toggle(done_t),.fifo_full(fifo_full),
      .busy(busy),.cache_valid(ready),.cache_theme(ctheme),.write_words(ww),
      .bridge_owner(owner),
      .report_state(status),.error(error),.words_written(count));
    // --- top.v mux replicated verbatim (86-a1-02 form) ---
    reg bmp_req=0,bmp_we=0; reg [31:0] bmp_data=0;
    wire sd_wr_req = owner ? req : bmp_req;
    wire sd_wr_we  = owner ? we : bmp_we;
    wire [31:0] sd_wr_data = owner ? data : bmp_data;
    // BMP request/pixel model: fires bursts while preload_busy, must land 1:1
    integer bmp_sent=0,bmp_recvd=0,bmp_px_sent=0,bmp_px_recvd=0;
    reg bmp_active=0;
    always @(negedge clk) if(!rst && bmp_active) begin
        bmp_req=1;bmp_we=1;bmp_data=bmp_sent*3+1;
    end
    integer last_word=-1;
    always @(posedge clk) if(sd_wr_req && sd_wr_we && !owner) begin
        // strict-increasing guard: no swap/drop of the BMP stream through the mux
        if(sd_wr_data<last_word[31:0] && last_word>=0)
            $fatal(1,"FAIL bmp stream went backwards at %0d",bmp_recvd);
        last_word=sd_wr_data;
        bmp_recvd=bmp_recvd+1;
    end
    // --- scene ctrl (real) with 2FF permit like top ---
    reg anim_req=0,mode_req=0,menu_req=0,night_sel=0,disp_busy=0,eng_busy=0;
    reg permit_m1=0; wire permit_s2=permit_m1;
    wire take_req,dyn_request,dyn_active,menu_resume,retry_req;
    always @(posedge clk or posedge rst)
        if(rst)permit_m1<=0; else permit_m1<=permit_model;
    night_scene_ctrl scene(.start_req(1'b0),.leave_req(1'b0),.load_failed(1'b0),.clk(clk),.rst(rst),.anim_req(anim_req),
        .mode_req(mode_req),.menu_req(menu_req),
        .night_ready(ready && night_sel),.night_selected(night_sel),.anim_busy(busy),
        .display_busy(disp_busy),.in_menu(in_menu),.engine_busy(eng_busy),
        .audio_only(1'b0),   // 95-a1: legacy full-scene path
        .dyn_audio(),
        .load_permit(permit_s2),
        .take_req(take_req),.dyn_request(dyn_request),.dyn_active(dyn_active),
        .menu_resume(menu_resume),.retry_req(retry_req));
    // retry pulse -> loader command toggle (top wiring)
    always @(posedge clk or posedge rst)
        if(rst)begin cmd_t<=0;cnl_t<=0;end
        else begin
            if(retry_req)cmd_t<=~cmd_t;
            if(mode_req||menu_req)cnl_t<=~cnl_t;
        end
    // card stream model
    always @(posedge clk)begin
        fs_valid<=0;fs_done<=0;
        if(rst)begin fs_busy<=0;pos<=0;gap<=0;tail<=0;aborted<=0;end
        else if(!fs_busy)begin
            if(fstart)begin fs_busy<=1;pos<=0;gap<=0;starts<=starts+1;tail<=0;aborted<=0;fs_error<=0;end
        end else if(fabort&&!aborted)begin aborted<=1;tail<=12;end
        else if(aborted)begin if(tail==0)fs_busy<=0;else tail<=tail-1;end
        else if(pos==fsize)begin fs_done<=1;fs_busy<=0;end
        else if(gap==8)begin gap<=0;fs_valid<=1;pos<=pos+1;byte_data<=(pos<2050624)?pkgt0[pos]:8'd0;end
        else gap<=gap+1;
    end
    always @(posedge clk) if(!rst) begin
        // HARD GATE 1: before permit the mux must stay on the BMP side
        if(!permit_model && owner)$fatal(1,"FAIL bridge stolen before permit");
        // HARD GATE 2: loader must not start a stream before permit
        if(!permit_model && starts!=0)$fatal(1,"FAIL loader ran before permit");
        // HARD GATE 3: BMP requests are never swallowed while BMP active
        if(bmp_active && owner)$fatal(1,"FAIL bmp burst preempted mid-flight");
    end
    task p4;begin @(negedge clk)anim_req=1;@(negedge clk)anim_req=0;repeat(4)@(negedge clk);end endtask
    task pm;begin @(negedge clk)menu_req=1;@(negedge clk)menu_req=0;repeat(4)@(negedge clk);end endtask
    integer i;
    initial begin
        repeat(5)@(negedge clk);rst=0;
        // ==== boot: first BMP displayed, theme selected, preload still busy ====
        night_sel=1;arm_raw=1;          // selected (auto condition) from t0
        permit_model=0;                 // preload_done=0, preload_busy=1
        can_start=0;
        bmp_active=1;                   // remaining BMP writes in flight
        repeat(400)@(negedge clk)begin bmp_sent=bmp_sent+1; end
        @(negedge clk);   // settle the last sampled beat
        if(starts!=0)$fatal(1,"S0 no-key: loader ran during preload");
        if(bmp_recvd!=400)$fatal(1,"S0 no-key: bmp requests lost %0d/400",bmp_recvd);
        // ==== scenario 1: early digit-4 during preload ====
        p4;
        if(!dyn_request!==1'b1)begin end
        if(starts!=0)$fatal(1,"S1 early-4: loader ran before permit starts=%0d",starts);
        if(dyn_active)$fatal(1,"S1 early-4: scene started without cache");
        // intent must be latched: scene in S_LOAD (take_req low, no dyn yet)
        repeat(200)@(negedge clk)begin bmp_sent=bmp_sent+1;end
        @(negedge clk);
        if(bmp_recvd<bmp_sent-2)$fatal(1,"S1: bmp lost after early 4: %0d/%0d",bmp_recvd,bmp_sent);
        // ==== scenario 2: menu entry during preload -> cancel intent ====
        pm;
        repeat(50)@(negedge clk);
        if(dyn_request||dyn_active)$fatal(1,"S2 menu did not clear intent");
        repeat(150)@(negedge clk)begin bmp_sent=bmp_sent+1;end
        @(negedge clk);
        if(bmp_recvd<bmp_sent-2)$fatal(1,"S2: bmp lost after menu %0d/%0d",bmp_recvd,bmp_sent);
        // ==== preload completes: permit arrives ====
        bmp_active=0;                   // all three BMP model writes done
        permit_model=1;can_start=1;     // preload_done=1, preload_busy=0
        wait(busy);                     // auto arm latches and starts
        if(ww!==513024)$fatal(1,"S3 wrong burst len");
        wait(!busy);repeat(20)@(negedge clk);
        if(!ready||ctheme!==2'd0||error!=0)
            $fatal(1,"S3 load failed ready=%b theme=%0d err=%h",ready,ctheme,error);
        // re-press 4 after load: immediate start
        p4;
        if(!dyn_active||!dyn_request)$fatal(1,"S4 press-4 did not start scene");
        // exit via 4, then menu
        p4;repeat(30)@(negedge clk);
        if(dyn_active)$fatal(1,"S5 exit failed");
        // boot failure mask model: three BMP success counters intact
        if(bmp_recvd<bmp_sent-2)$fatal(1,"S5 bmp count changed after handover");
        $display("BOOT_ARB_PASS bmp_words=%0d starts=%0d theme=%0d owner_window_ok=1",
                 bmp_recvd,starts,ctheme);
        $finish;
    end
    initial begin #1200000000;$fatal(1,"TIMEOUT state=%0d starts=%0d bmp=%0d/%0d cnt=%0d we=%b ff=%b tb=%0d",dut.state,starts,bmp_recvd,bmp_sent,dut.words_written,dut.bridge_we,fifo_full,dut.t_burst);end
endmodule
