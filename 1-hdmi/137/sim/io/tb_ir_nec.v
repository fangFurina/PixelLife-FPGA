`timescale 1ns/1ps
// Independent active-low NEC generator: transmit bytes low bit first,
// include stop mark, vary durations without consulting decoder internals.
module tb_ir_nec;
    parameter integer CPU=1;
    reg clk=0,rst_n=0,ir=1,ma=0;
    always #10 clk=~clk;
    wire ev,rep,fv,rv,tick,av;
    wire [7:0] cmd,addr,drops,frames,repeats;
    wire [2:0] action,status;
    ir_nec_dec #(.CLK_PER_US(CPU)) dut(.clk(clk),.rst_n(rst_n),.ir_in(ir),
        .ir_lvl(),.key_ev(ev),.key_cmd(cmd),.repeat_ev(rep),.drop_cnt(drops),
        .frame_valid(fv),.repeat_valid(rv),.key_addr(addr),.frame_count(frames),
        .repeat_count(repeats),.us_tick(tick));
    wire treq;
    wire rreq;
    wire oreq;
    wire creq;
    wire areq;                   // 92-a4: '#' -> anim_req
    wire pup,pdn,pobj;           // 92-a3: param up/down/object pulses
    ir_keymap #(.ANIMATION(1)) keys(.clk(clk),.rst_n(rst_n),.us_tick(tick),.mode_audio(ma),   // 92-a4: # -> anim needs ANIMATION
        .frame_valid(fv),.repeat_valid(rv),.key_addr(addr),.key_cmd(cmd),
        .action_valid(av),.action(action),.map_status(status),.tone_req(treq),.rst_req(rreq),.osd_req(oreq),.car_req(creq),.anim_req(areq),
        .param_up_req(pup),.param_dn_req(pdn),.param_obj_req(pobj));
    integer errors=0,nf=0,nr=0,na=0,ew=0,n0,a0,r0,i;
    integer nt=0;
    integer nrst=0;
    integer nos=0;
    integer nm=0;   // (mode_req retired 92-a4; kept var for legacy sections below = 0)
    integer ncar=0;
    integer npu=0,npd=0,nobj=0,nanim=0;   // 92-a3/92-a4
    always @(posedge clk) if(treq) nt=nt+1;
    always @(posedge clk) if(rreq) nrst=nrst+1;
    always @(posedge clk) if(oreq) nos=nos+1;
    always @(posedge clk) if(areq) nanim=nanim+1;
    always @(posedge clk) if(creq) ncar=ncar+1;
    always @(posedge clk) if(pup) npu=npu+1;      // 92-a3
    always @(posedge clk) if(pdn) npd=npd+1;
    always @(posedge clk) if(pobj) nobj=nobj+1;
    reg [7:0] codes[0:16];
    reg [31:0] raw;
    reg ev_d=0,fv_d=0,rv_d=0;
    always @(negedge clk)if(rst_n)begin
        if(fv)nf=nf+1;
        if(rv)nr=nr+1;
        if(av)na=na+1;
        if((fv && fv_d)||(rv && rv_d))begin errors=errors+1;$display("FAIL event width");end
        if(ev)ew=ew+1;
        if(!ev && ev_d)begin
            if(ew!=8)begin errors=errors+1;$display("FAIL stretched width %d",ew);end
            ew=0;
        end
        ev_d=ev;fv_d=fv;rv_d=rv;
    end
    task check;input ok;input [511:0] label;
        begin if(ok!==1'b1)begin errors=errors+1;$display("FAIL %s t=%t",label,$time);end end
    endtask
    task level;input value;input integer us;
        begin ir=value;repeat(us*CPU)@(posedge clk);#1;end
    endtask
    task sendraw;
        input [31:0] data;input integer count;input integer mark;
        input integer space0;input integer space1;input integer stop;
        integer b;
        begin
            level(0,9000);level(1,4500);
            for(b=0;b<count;b=b+1)begin level(0,mark);level(1,data[b]?space1:space0);end
            if(stop>0)level(0,stop);
            level(1,10000);
        end
    endtask
    task frame;input [7:0] a,c;
        begin sendraw({~c,c,~a,a},32,560,560,1690,560);end
    endtask
    task repeat_frame;
        begin level(0,9000);level(1,2250);level(0,560);level(1,10000);end
    endtask
    initial begin
        codes[0]=8'h46;codes[1]=8'h15;codes[2]=8'h44;codes[3]=8'h43;
        codes[4]=8'h40;codes[5]=8'h42;codes[6]=8'h16;codes[7]=8'h19;
        codes[8]=8'h0d;codes[9]=8'h0c;codes[10]=8'h18;codes[11]=8'h5e;
        codes[12]=8'h08;codes[13]=8'h1c;codes[14]=8'h5a;codes[15]=8'h52;codes[16]=8'h4a;
        #93;rst_n=1;level(1,100);
        repeat_frame;check(nr==1 && na==0,"orphan repeat no action");
        for(i=0;i<17;i=i+1)begin
            n0=nf;frame(0,codes[i]);check(nf==n0+1 && cmd==codes[i] && addr==0,"all 17 bytes");
        end
        check(na==6,"only six functional keys");
        check(npu==1 && npd==1 && nobj==1,"UP/DOWN/digit-5 dedicated pulses (92-a3 dual-fire)");
        // Replay the user's seven valid frame commands. Long gaps match
        // separate physical presses; verify each action, including duplicate *.
        level(1,230000);frame(0,8'h16);check(action==2,"capture * first");
        level(1,230000);frame(0,8'h16);check(action==2,"capture * second");
        frame(0,8'h18);check(action==3,"capture UP");
        frame(0,8'h08);check(action==5,"board corrected LEFT is 08");
        frame(0,8'h52);check(action==4,"capture DOWN");
        frame(0,8'h5A);check(action==6,"board corrected RIGHT is 5A");
        frame(0,8'h1C);check(action==1,"capture OK");
        frame(0,8'h16);a0=na;
        repeat(3)begin level(1,86000);repeat_frame;end
        check(na==a0,"held repeat suppressed");
        frame(0,8'h16);check(na==a0,"held full frames suppressed");
        frame(0,8'h1C);check(na==a0+1 && action==1,"different key immediate");
        level(1,230000);frame(0,8'h1C);check(na==a0+2,"release then same key");
        frame(8'h12,8'h16);a0=na;repeat_frame;check(na==a0 && status==3,"address rejects session");
        ma=1;frame(0,8'h16);ma=0;level(1,100);repeat_frame;
        check(na==a0,"mode change orphan repeat");
        frame(0,8'h18);check(na==a0+1,"mode recovery");
        // 79-a1-01: digit-1 (0x45) = dedicated audio test-tone request.
        ma=0;level(1,230000);n0=nt;frame(0,8'h45);
        check(nt==n0+1 && status==1,"image digit-1 tone request (79-a1-02)");
        ma=1;frame(0,8'h45);check(nt==n0+2 && status==1,"audio digit-1 tone request");
        frame(0,8'h45);check(nt==n0+2 && status==4,"held duplicate digit-1 suppressed");
        level(1,230000);frame(0,8'h45);check(nt==n0+3,"release then digit-1 repeats");
        // 79-a1-03: digit-0 (0x19) = global reset request, any mode.
        n0=nrst;frame(0,8'h19);check(nrst==n0+1 && status==1,"image digit-0 reset request");
        frame(0,8'h19);check(nrst==n0+1 && status==4,"held duplicate digit-0 suppressed");
        ma=1;level(1,230000);frame(0,8'h19);check(nrst==n0+2 && status==1,"audio digit-0 reset request");
        ma=0;level(1,230000);
        // 79-a1-04: digit-2 (0x46) = OSD toggle request, any mode.
        n0=nos;frame(0,8'h46);check(nos==n0 && status==2,"image digit-2 reserved");
        ma=1;frame(0,8'h46);check(nos==n0 && status==2,"audio digit-2 reserved");
        frame(0,8'h46);check(nos==n0 && status==4,"held duplicate digit-2 suppressed");
        ma=0;level(1,230000);
        // 92-a4: '#' (0x0D) = dynamic start/stop request (anim pipeline), any
        // mode, single fire per press. A TB-driven mode flip still retires the
        // held session (K=5) -- model kept via direct ma toggle.
        n0=nanim;frame(0,8'h0D);check(nanim==n0+1 && status==1,"image hash anim request (92-a4)");
        repeat(2)@(posedge clk);ma=1;repeat(2)@(posedge clk);
        check(status==5,"mode flip retires session (K=5)");
        level(1,230000);frame(0,8'h0D);check(nanim==n0+2 && status==1,"hash after flip fires fresh");
        frame(0,8'h0D);check(nanim==n0+2 && status==4,"held duplicate hash suppressed");
        repeat(2)@(posedge clk);ma=0;level(1,230000);
        // 79-a1-07: digit-3 (0x47) = carousel auto/manual toggle request, any mode.
        // Unlike '#', the flip does not change mode_audio, so held repeats dedup
        // (K=4) instead of session-retire (K=5).
        n0=ncar;frame(0,8'h47);check(ncar==n0+1 && status==1,"image digit-3 carousel request");
        frame(0,8'h47);check(ncar==n0+1 && status==4,"held duplicate digit-3 suppressed");
        ma=1;level(1,230000);frame(0,8'h47);check(ncar==n0+2 && status==1,"audio digit-3 carousel request");
        ma=0;level(1,230000);
        // ---- 92-a3 batch-1: UP/DOWN repeat re-fire (long-press adjust) ----
        a0=na;n0=npu;frame(0,8'h18);
        check(npu==n0+1 && na==a0+1 && status==1,"fresh UP fires param pulse + nav action");
        frame(0,8'h18);check(npu==n0+1 && status==4,"held full frame suppressed");
        repeat(3)begin level(1,86000);repeat_frame;end
        check(npu==n0+4 && na==a0+1,"UP repeats re-fire param only, no nav re-action");
        level(1,230000);n0=npd;frame(0,8'h52);
        check(npd==n0+1 && status==1,"fresh DOWN fires param pulse");
        // ---- 92-a3: digit-5 object toggle, any mode, single fire ----
        n0=nobj;frame(0,8'h40);check(nobj==n0+1 && status==1,"digit-5 object toggle");
        frame(0,8'h40);check(nobj==n0+1 && status==4,"held digit-5 suppressed");
        ma=1;level(1,230000);frame(0,8'h40);check(nobj==n0+2 && status==1,"digit-5 works in audio mode");
        // ---- 92-a4: audio-mode LEFT/RIGHT rejected again (mode deleted, no track source) ----
        ma=1;level(1,230000);a0=na;frame(0,8'h08);
        check(na==a0 && status==5,"audio LEFT rejected (92-a4)");
        level(1,230000);frame(0,8'h5A);check(na==a0 && status==5,"audio RIGHT rejected (92-a4)");
        ma=0;level(1,230000);a0=na;
        frame(0,8'h08);check(na==a0+1,"image LEFT is nav action again");
        level(1,230000);
        n0=nf;raw=32'hBD42FF00;
        sendraw(raw^32'h00000100,32,560,560,1690,560);
        sendraw(raw^32'h01000000,32,560,560,1690,560);
        check(nf==n0,"both complement failures");
        sendraw(raw,31,560,560,1690,560);
        sendraw(raw,32,560,560,1690,0);
        sendraw(raw,32,560,560,1690,800);
        check(nf==n0,"truncated bit / missing stop / invalid stop");
        r0=nr;level(0,9000);level(1,15000);check(nr==r0,"high timeout is not repeat");
        level(0,9000);level(1,2250);level(0,800);level(1,12000);
        check(nr==r0,"repeat must have valid stop");
        level(0,20000);level(1,20000);check(nf==n0,"stuck input recover");
        level(0,50);level(1,10000);check(nf==n0,"short glitch");
        sendraw(32'h7F80FF00,32,420,420,1268,420);
        check(nf==n0+1 && cmd==8'h80,"lower windows and last bit zero");
        sendraw(raw,32,700,700,2112,700);
        check(nf==n0+2 && cmd==8'h42,"upper windows and last bit one");
        level(0,9000);level(1,4500);level(0,560);rst_n=0;
        level(1,100);rst_n=1;level(1,200);n0=nf;
        frame(0,8'h5A);check(nf==n0+1,"reset interrupts reception then recovers");
        if(errors==0)$display("TB_IR_NEC ALL PASS CPU=%0d",CPU);
        else $fatal(1,"TB_IR_NEC FAILED errors=%0d",errors);
        $finish;
    end
    initial begin #(64'd300000000*CPU);$fatal(1,"FAIL NEC timeout");end   // 92-a3: watchdog 200ms->300ms (batch-1 blocks add ~50ms sim)
endmodule
