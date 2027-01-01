`timescale 1ns/1ps
// Production reader + vendor controller: refresh must preserve stream length
// and address order when a pending burst is stalled for maintenance.
module tb_sdram_refresh_reader;
    reg clk=0,rst=1,req=0;
    always #4 clk=~clk;
    wire ready,refresh,busy,ren,valid,ack,done;
    wire [20:0] addr;
    reg write_req=0;
    wire wen,write_ack,write_done,read_busy,write_busy;
    wire [20:0] write_addr;
    wire ras_n,cas_n,we_n;
    tri [31:0] dq;
    reg [1:0] bank=0;
    reg [20:0] length=1024;
    integer sent=0,received=0,refs=0,pass=0,written=0;
    integer cycles=0,last_ref=0,max_gap=0,window_cycles=0,max_window=0;
    integer refresh_history[0:2047];
    time start_time,elapsed,max_line=0;
    sdram memory (
        .Clk(clk),.Clk_sft(~clk),.Rst(rst),
        .Sdr_init_done(ready),.Sdr_init_ref_vld(refresh),.Sdr_busy(busy),
        .App_wr_en(wen),.App_wr_addr(write_addr),
        .App_wr_dm(4'b0),.App_wr_din({11'd0,write_addr}),
        .App_rd_en(ren),.App_rd_addr(addr),.Sdr_rd_en(valid),.Sdr_rd_dout(),
        .SDRAM_CLK(),.SDR_RAS(ras_n),.SDR_CAS(cas_n),.SDR_WE(we_n),
        .SDR_BA(),.SDR_ADDR(),.SDR_DM(),.SDR_DQ(dq)
    );
    frame_fifo_read #(.BURST_SIZE(256)) reader (
        .rst(rst),.mem_clk(clk),.Sdr_init_done(ready),
        .Sdr_init_ref_vld(refresh),.Sdr_busy(busy),.Sdr_rd_en(valid),
        .App_wr_busy(write_busy),.O_rd_busy(read_busy),.App_rd_en(ren),.App_rd_addr(addr),
        .read_req(req),.read_req_ack(ack),.read_finish(done),.read_idle(),
        .read_addr_0(21'd0),.read_addr_1(21'd480000),
        .read_addr_2(21'd960000),.read_addr_3(21'd1440000),
        .read_addr_index(bank),.read_len(length),.fifo_aclr(),.wrusedw(10'd0)
    );
    frame_fifo_write #(.BURST_SIZE(256)) writer (
        .rst(rst),.mem_clk(clk),.Sdr_init_done(ready),
        .Sdr_init_ref_vld(refresh),.Sdr_busy(busy),.App_rd_busy(read_busy),
        .O_wr_busy(write_busy),.App_wr_en(wen),.App_wr_addr(write_addr),
        .write_req(write_req),.write_req_ack(write_ack),.write_finish(write_done),
        .write_addr_0(21'd0),.write_addr_1(21'd480000),
        .write_addr_2(21'd960000),.write_addr_3(21'd1440000),
        .write_addr_index(bank),.write_len(21'd480000),.fifo_aclr(),.rdusedw(10'd512)
    );
    always @(posedge clk) if (!rst && ready) begin
        cycles=cycles+1;
        if(refresh && (ren || wen || valid)) begin
            $display("FAIL refresh overlaps an application transfer cycle=%0d",cycles); $finish;
        end
        if (ren) begin
            if (addr !== bank*480000+sent) begin
                $display("FAIL reader address bank=%0d sent=%0d addr=%0d",bank,sent,addr); $finish;
            end
            sent=sent+1;
        end
        if (valid) received=received+1;
        if (wen) begin
            if(write_addr !== bank*480000+written) begin
                $display("FAIL writer address bank=%0d word=%0d",bank,written); $finish;
            end
            written=written+1;
        end
        if ({ras_n,cas_n,we_n}===3'b001) begin
            if(cycles-last_ref>max_gap) max_gap=cycles-last_ref;
            if(refs>0 && cycles-last_ref<20) begin
                $display("FAIL duplicate refresh commands"); $finish;
            end
            last_ref=cycles;
            if(refs>=2048) begin
                window_cycles=cycles-refresh_history[refs%2048];
                if(window_cycles>max_window) max_window=window_cycles;
                if(window_cycles>8000000) begin
                    $display("FAIL frame traffic retention window"); $finish;
                end
            end
            refresh_history[refs%2048]=cycles;
            refs=refs+1;
        end
        if(cycles-last_ref>2400) begin
            $display("FAIL refresh starved during frame traffic gap=%0d",cycles-last_ref); $finish;
        end
    end
    initial begin
        repeat(16) @(negedge clk); rst=0;
        wait(ready===1'b1);
        for(pass=0;pass<40;pass=pass+1) begin
            // Sweep the request synchronizer/start pipeline across a deadline.
            // This catches a burst launched on the same edge as maintenance.
            if(pass<32) begin
                wait(memory.refresh_state==0 && memory.refresh_tick==11'd1920);
                repeat(pass) @(negedge clk);
            end
            @(negedge clk);
            bank=pass%4; length=(pass<32)?1024:480000;
            sent=0; received=0; req=1; start_time=$time;
            wait(ack); @(negedge clk); req=0;
            if(pass==0) begin
                // Place one deadline exactly on S_CHECK_FIFO -> S_READ_BURST.
                wait(reader.state==2);
                @(negedge clk); force memory.refresh_tick=11'd1952;
                @(negedge clk); release memory.refresh_tick;
            end
            wait(done); repeat(24) @(negedge clk);
            if(sent!=length || received!=length) begin
                $display("FAIL reader length pass=%0d sent=%0d received=%0d expected=%0d",pass,sent,received,length); $finish;
            end
            elapsed=$time-start_time;
            if(pass<32 && elapsed>max_line) max_line=elapsed;
            if(pass>=32) $display("READER_FRAME pass=%0d refresh_commands=%0d elapsed_ns=%0d",pass,refs,elapsed);
        end
        for(pass=0;pass<8;pass=pass+1) begin
            @(negedge clk); bank=pass%4; written=0; write_req=1;
            wait(write_ack); @(negedge clk); write_req=0;
            wait(write_done); repeat(24) @(negedge clk);
            if(written!=480000) begin $display("FAIL writer word count=%0d",written); $finish; end
        end
        if(refs<2049 || max_window==0) begin $display("FAIL missing retention window coverage"); $finish; end
        $display("SDRAM_REFRESH_READER PASS read_transfers=40 write_frames=8 refresh_commands=%0d max_1024_read_ns=%0d max_gap_cycles=%0d max_2048_window_cycles=%0d",refs,max_line,max_gap,max_window);
        $finish;
    end
    initial begin #300000000; $display("FAIL reader timeout"); $finish; end
endmodule
