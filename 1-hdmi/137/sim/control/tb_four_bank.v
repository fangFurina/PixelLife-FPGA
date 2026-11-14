`timescale 1ns/1ps
module tb_four_bank;
    reg clk=0,rst=1;
    always #10 clk=~clk;
    reg idle=1,done=0,err=0,wr_req=0,px=0,ack=0,done_t=0;
    reg [3:0] count=4;
    wire start,abort,req,pixel,complete,busy;
    wire [1:0] bank;
    wire [3:0] valid,failed;
    wire [7:0] error_code;
    wire [31:0] m0,m1,m2,m3;
    integer failures=0,i;
    four_bank_load #(.FRAME_WORDS(20'd8),.MS_DIV_LAST(16'd3),.TIMEOUT_MS(14'd200)) dut(
        .clk(clk),.rst(rst),.image_count(count),.source_idle(idle),.scan_busy(1'b0),.aud_busy(1'b0),
        .source_done(done),.source_error(err),.source_width(16'd800),.source_height(16'd600),
        .source_write_req(wr_req),.source_pixel(px),.source_data(32'h12345600),
        .bridge_ack(ack),.bridge_done_toggle(done_t),.source_start(start),.source_abort(abort),
        .load_bank(bank),.bridge_req(req),.bridge_pixel(pixel),.bridge_data(),
        .bank_valid(valid),.bank_failed(failed),.meta0(m0),.meta1(m1),.meta2(m2),.meta3(m3),
        .preload_done(complete),.busy(busy),.error_code(error_code));
    task check;
        input condition; input [511:0] label;
        begin if(condition!==1'b1) begin $display("FAIL %s",label);failures=failures+1;end end
    endtask
    task tick; begin @(posedge clk);#1;end endtask
    task reset_all;
        begin @(negedge clk);rst=1;idle=1;done=0;err=0;wr_req=0;px=0;ack=0;done_t=0;
            repeat(5)tick;@(negedge clk);rst=0;end
    endtask
    task begin_load;
        input [1:0] expected;
        begin
            wait(start);check(bank==expected,"load bank");@(negedge clk);idle=0;wr_req=1;
            repeat(5)tick;check(req,"bridge request");
            @(negedge clk);ack=1;
            repeat(5)tick;@(negedge clk);wr_req=0;
            repeat(5)tick;@(negedge clk);ack=0;
            repeat(5)tick;
        end
    endtask
    task send_pixels;
        input integer n;
        integer k;
        begin
            for(k=0;k<n;k=k+1) begin
                @(negedge clk);px=1;tick;@(negedge clk);px=0;tick;
            end
        end
    endtask
    task source_finish;
        begin @(negedge clk);done=1;idle=1;tick;@(negedge clk);done=0;end
    endtask
    task memory_finish;
        begin @(negedge clk);done_t=~done_t;repeat(6)tick;end
    endtask
    initial begin
        reset_all;
        for(i=0;i<4;i=i+1) begin
            begin_load(i);
            send_pixels(8);
            if(i[0]) begin
                memory_finish;
                check(!valid[i],"memory alone must not publish");
                source_finish;
            end else begin
                source_finish;repeat(5)tick;
                check(!valid[i],"decode alone must not publish");
                memory_finish;
            end
            wait(valid[i]);
        end
        wait(complete);check(valid==15 && failed==0,"four banks resident");
        check(m3=={16'd800,16'd600},"metadata publication");
        repeat(20)begin tick;check(!start,"no cyclic reload");end
        count=1;reset_all;
        begin_load(0);send_pixels(3);
        @(negedge clk);err=1;tick;@(negedge clk);err=0;idle=1;
        repeat(8)tick;check(valid==0,"partial failure invalid");
        memory_finish; // Late completion of the abandoned transaction.
        begin_load(0);send_pixels(8);source_finish;
        repeat(10)tick;check(valid==0,"stale done must not validate retry");
        memory_finish;wait(complete);check(valid==1 && failed==0,"retry succeeds");
        reset_all;
        begin_load(0);@(negedge clk);err=1;tick;@(negedge clk);err=0;idle=1;
        begin_load(0);@(negedge clk);err=1;tick;@(negedge clk);err=0;idle=1;
        wait(complete);check(valid==0 && failed==1,"second failure stops slot");
        reset_all;
        begin_load(0);send_pixels(8);source_finish;
        wait(abort);check(error_code==8'h73,"missing memory completion times out");
        $display("FOUR_BANK_LOAD failures=%0d",failures);
        if(failures) $fatal(1,"FAIL load"); else $finish;
    end
    initial begin #1000000;$fatal(1,"FAIL test timeout");end
endmodule

module tb_four_bank_player;
    reg clk=0,rst=1,key=0,ack=0,aud=0,preloaded=0,select=0;
    reg [1:0] selected=0;
    reg [3:0] valid=0;
    reg manual=1;
    always #10 clk=~clk;
    wire req,auto_mode,busy;
    wire [1:0] bank;
    wire [31:0] meta;
    wire [15:0] period;
    integer failures=0,i;
    four_bank_player #(.MS_DIV_LAST(16'd3)) dut(
        .clk(clk),.rst(rst),.sw_mode(1'b1),.key_next(key),.aud_busy(aud),.preload_done(preloaded),
        .period_ms(16'd10),.bank_valid(valid),.meta0(32'd0),.meta1(32'd1),.meta2(32'd2),.meta3(32'd3),
        .select_valid(select),.select_bank(selected),.ack_toggle(ack),
        .request_toggle(req),.request_bank(bank),.request_meta(meta),
        .auto_mode(auto_mode),.busy(busy),.last_period_ms(period));
    task tick;begin @(posedge clk);#1;end endtask
    task check;input c;input [511:0] label;
        begin if(c!==1'b1)begin $display("FAIL %s",label);failures=failures+1;end end
    endtask
    task press;
        begin @(negedge clk);key=1;repeat(8)tick;@(negedge clk);key=0;repeat(5)tick;end
    endtask
    task finish;
        begin @(negedge clk);ack=req;repeat(4)tick;end
    endtask
    initial begin
        force dut.mode_level=manual;
        repeat(5)tick;@(negedge clk);rst=0;valid=1;
        wait(busy);check(bank==0 && meta==0,"first bank request");
        repeat(80)tick;check(bank==0 && busy,"hold descriptor until ACK");
        finish;valid=15;
        press;check(bank==1 && busy,"one long key gives one target");
        press;press;check(bank==1 && meta==1,"queued keys cannot mutate in-flight descriptor");
        finish;wait(bank==3);check(busy && meta==3,"latest queued target");
        finish;
        @(negedge clk);selected=2;select=1;tick;@(negedge clk);select=0;
        wait(bank==2);finish;
        valid=4'b0101;press;wait(bank==0);finish;
        @(negedge clk);selected=1;select=1;tick;@(negedge clk);select=0;
        repeat(12)tick;check(!busy && bank==0,"invalid direct target ignored");
        manual=0;
        repeat(100)tick;check(!busy,"preload gates automatic timer");
        preloaded=1;
        wait(busy);check(bank==2 && period==10,"automatic period and skip invalid");
        repeat(100)tick;check(bank==2,"timer cannot interrupt transition");
        finish;
        aud=1;press;check(!busy,"audio holds pending key");
        aud=0;wait(busy);check(bank==0,"pending key resumes after audio");finish;
        check(failures==0,"player test summary");
        $display("FOUR_BANK_PLAYER failures=%0d",failures);
        if(failures)$fatal(1,"FAIL player");else $finish;
    end
    initial begin #1000000;$fatal(1,"FAIL player timeout");end
endmodule

module tb_four_bank_uart;
    reg clk=0,sdclk=0,rst_n=0;
    always #10 clk=~clk;
    always #11 sdclk=~sdclk;
    wire start;
    wire [7:0] data;
    reg done=0;
    reg [7:0] line[0:159];   // 75-a2: 状态行 141B > 128, 缓冲扩容
    integer n=0,banners=0,statuses=0,errors=0,j;
    // Formal identity: 137_a1_02 (UART: 37_a1_02 boot, bit=37A10002).
    // Existing 32-bit identity convention encodes project 102 as 02 on UART.
    reg [8*27-1:0] banner="37_a1_02 boot, bit=37A10002";
    reg [8*10-1:0] suffix=" BK=F/0/75";   // 末段=TB激励的bank错误码8'h75(缩略图欠载码), 非工程号
    uart_status_reporter #(.REPORT_CLKS(1000),.BOOT_CLKS(20),
        .BIT_ID(32'h37A1_0002),.BANK_STATUS(1),
        .THUMBNAIL_BUILD(1),.INTERACTIVE_BUILD(0)) dut(
        .clk(clk),.rst_n(rst_n),.sd_clk(sdclk),.tx_busy(1'b0),.tx_done(done),
        .tx_start(start),.tx_data(data),.sd_state_code(4'd1),.sd_image_index(4'd3),
        .sd_image_count(4'd4),.sd_busy(1'b0),.sd_auto_mode(1'b1),.sd_wav_count(3'd0),
        .sd_dbg_state(5'd7),.sd_dbg_skip(4'd0),.sd_mnt_ok(1'b1),.sd_mnt_err(8'd0),
        .sd_tbl_count(5'd4),.sd_scan_guard(1'b0),.bright_lvl(4'd5),.contrast_lvl(4'd5),
        .disp_region(1'b1),.legacy_mode(1'b0),.period_ms(16'd3000),
        .aud_obs(2'd0),.aud_underrun(16'd0),.ev_req(1'b0),.ev_code(8'd0),
        .ev_cnt(12'd0),.ev_src(1'b0),.ev_ack(),
        .sd_bank_valid(4'hf),.sd_bank_failed(4'd0),
        .sd_bank_error(8'h75),
        .sd_theme_active(2'd2),.sd_theme_active_valid(1'b1),   // 75-a2: TH=2
        .sd_theme_tv_mask(4'hf));                              // TV=F
    always @(posedge clk)done<=start;
    always @(negedge clk)if(start)begin
        line[n]=data;n=n+1;
        if(data==10)begin
            if(line[0]==banner[26*8+:8] && line[1]==banner[25*8+:8])begin // Derive both project digits from the asserted identity.
                if(n!=29)errors=errors+1;
                for(j=0;j<27;j=j+1)if(line[j]!==banner[(26-j)*8+:8])errors=errors+1;
                banners=banners+1;
            end else if(line[0]=="N")begin
                if(n!=128)errors=errors+1;
                // 75-a2: 尾部主题字段 " TH=2TV=F"
                if(line[118]!=="T"||line[119]!=="H"||line[120]!=="="||line[121]!=="2"||
                   line[122]!=="T"||line[123]!=="V"||line[124]!=="="||line[125]!=="F")errors=errors+1;
                if(line[57]!=="L" || line[58]!=="G" || line[59]!=="=" || line[60]!=="0")
                    errors=errors+1;
                for(j=0;j<10;j=j+1)if(line[107+j]!==suffix[(9-j)*8+:8])errors=errors+1;
                statuses=statuses+1;
            end
            n=0;
        end
    end
    initial begin
        for(j=0;j<16;j=j+1)
            if(dut.full_diag.ascii_byte(dut.full_diag.hexc(j[3:0])) !== ((j<10) ? 8'h30+j : 8'h37+j))
                $fatal(1,"FAIL hex conversion value=%0d",j);
        repeat(5)@(negedge clk);rst_n=1;
        wait(statuses==3);
        if(errors || banners!=1)$fatal(1,"FAIL UART errors=%0d banners=%0d",errors,banners);
        $display("FOUR_BANK_UART137 PASS");
        $finish;
    end
    initial begin #1000000;$fatal(1,"FAIL UART timeout");end
endmodule

module tb_four_bank_display;
    reg clk=0,rst=1;
    always #12.5 clk=~clk;
    reg vs=0,prep=0,rdack=0,req=0;
    reg [1:0] target=0;
    reg [31:0] meta=32'h03200258;
    wire ack,have,commit;
    wire [1:0] readbank,active;
    wire [31:0] active_meta;
    wire [8:0] alpha;
    wire [2:0] state;
    integer failures=0,i;
    four_bank_display dut(.clk(clk),.rst(rst),.vs(vs),.prepare_tick(prep),
        .read_ack(rdack),.request_toggle(req),.request_bank(target),
        .request_meta(meta),.ack_toggle(ack),.read_bank(readbank),.active_bank(active),
        .active_meta(active_meta),.have_image(have),.alpha(alpha),.commit(commit),
        .debug_state(state));
    wire ref_ack,ref_have,ref_commit;
    wire [1:0] ref_readbank,ref_active;
    wire [31:0] ref_meta;
    wire [8:0] ref_alpha;
    wire [2:0] ref_state;
    four_bank_display_a1 reference(
        .clk(clk),.rst(rst),.vs(vs),.prepare_tick(prep),.read_ack(rdack),
        .fade_enable(1'b1),.request_toggle(req),.request_bank(target),.request_meta(meta),
        .ack_toggle(ref_ack),.read_bank(ref_readbank),.active_bank(ref_active),
        .active_meta(ref_meta),.have_image(ref_have),.alpha(ref_alpha),
        .commit(ref_commit),.debug_state(ref_state));
    always @(posedge clk)begin
        #2;
        if({ack,have,commit,readbank,active,active_meta,alpha,state} !==
           {ref_ack,ref_have,ref_commit,ref_readbank,ref_active,ref_meta,ref_alpha,ref_state})
            $fatal(1,"FAIL fixed fade differs from accepted A1 fade path");
    end
    task tick;begin @(posedge clk);#1;end endtask
    task check;input c;input [511:0] label;
        begin if(c!==1'b1)begin $display("FAIL %s",label);failures=failures+1;end end
    endtask
    task frame;
        begin @(negedge clk);vs=1;repeat(4)tick;@(negedge clk);vs=0;repeat(4)tick;end
    endtask
    task request;input [1:0] b;
        begin @(negedge clk);target=b;meta={14'd0,b,16'd600};req=~req;repeat(8)tick;end
    endtask
    task prepare_and_read;
        input [1:0] b;
        begin
            @(negedge clk);prep=1;tick;@(negedge clk);prep=0;
            check(readbank==b,"prepared index");
            frame;check(ack!=req,"no confirmation before bridge ACK");
            @(negedge clk);rdack=1;repeat(6)tick;@(negedge clk);rdack=0;
            check(active==b && active_meta==meta,"metadata and bank commit together");
        end
    endtask
    task fade_in;
        begin
            check(alpha==0 && ack!=req,"commit starts black, not direct");
            for(i=1;i<=16;i=i+1)begin
                frame;
                check(alpha==i*16,"fade-in 16-step envelope");
                if(i<16)check(ack!=req,"do not ACK early");
            end
            check(ack==req && alpha==256,"fade-in complete");
        end
    endtask
    task switch_to;
        input [1:0] b;
        reg [1:0] previous;
        begin
            previous=active;
            request(b);
            for(i=1;i<=16;i=i+1)begin
                frame;
                check(alpha==256-i*16,"fade-out 16-step envelope");
                check(active==previous && readbank==previous,"hold old bank through fade-out");
            end
            prepare_and_read(b);
            fade_in;
        end
    endtask
    initial begin
        repeat(5)tick;@(negedge clk);rst=0;
        request(0);check(!have && alpha==0,"boot remains hidden");
        prepare_and_read(0);check(have,"first bank zero commits");
        fade_in;
        switch_to(3);switch_to(1);switch_to(2);switch_to(0);
        request(3);frame;
        @(negedge clk);rst=1;repeat(4)tick;
        check(!have && alpha==0 && ack==0,"reset during fade");
        $display("FOUR_BANK_DISPLAY failures=%0d",failures);
        if(failures)$fatal(1,"FAIL display");else $finish;
    end
    initial begin #1000000;$fatal(1,"FAIL display timeout");end
endmodule
