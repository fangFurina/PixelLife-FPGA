`timescale 1ns/1ps
`include "./src/sdram/enc_file/global_def.v"

// Observe actual controller command pins, including the vendor encrypted core.
// The expected period is independently specified for 125 MHz / 2048 rows.
module tb_sdram_refresh;
    reg clk=0;
    always #4 clk=~clk;
    reg rst=1;
    wire rd, wr;
    reg [20:0] addr=0;
    wire ready, refresh, busy, data_valid;
    wire ram_clk, ras_n, cas_n, we_n;
    wire [1:0] ba;
    wire [10:0] row;
    wire [3:0] dm;
    wire [31:0] data;
    tri [31:0] dq;
    integer cycles=0, last_refresh=0, commands=0, max_gap=0;
    integer reads=0, writes=0, phase=0, before_count=0, gap=0;
    integer slot=0, requests=0;
    integer refresh_history[0:2047];
    integer max_window=0, window_cycles=0;
    sdram dut (
        .Clk(clk),.Clk_sft(~clk),.Rst(rst),
        .Sdr_init_done(ready),.Sdr_init_ref_vld(refresh),.Sdr_busy(busy),
        .App_wr_en(wr),.App_wr_addr(addr),
        .App_wr_dm(4'b0),.App_wr_din(32'h5aa56996),
        .App_rd_en(rd),.App_rd_addr(addr),
        .Sdr_rd_en(data_valid),.Sdr_rd_dout(data),
        .SDRAM_CLK(ram_clk),.SDR_RAS(ras_n),.SDR_CAS(cas_n),
        .SDR_WE(we_n),.SDR_BA(ba),.SDR_ADDR(row),.SDR_DM(dm),.SDR_DQ(dq)
    );
    // Like frame_fifo_read/write, gate a sustained demand with busy/refresh.
    // Alternate mixed traffic in blocks with a 32-cycle drain interval.
    wire permit = !rst && ready && !busy && !refresh;
    wire mixed_active = (slot % 1024) < 992;
    assign rd = permit && ((phase==1) || (phase==3 && mixed_active && slot[10]));
    assign wr = permit && ((phase==2) || (phase==3 && mixed_active && !slot[10]));
    always @(posedge clk) begin
        if (!rst && ready) slot<=slot+1;
        if (rd || wr) begin
            addr<=addr+1'b1;
            requests<=requests+1;
        end
    end
    always @(posedge clk) begin
        #1;
        if (!rst && ready) begin
            cycles=cycles+1;
            if ({ras_n,cas_n,we_n}===3'b001) begin
                gap=cycles-last_refresh;
                if (gap>max_gap) max_gap=gap;
                last_refresh=cycles;
                if (commands>=2048) begin
                    window_cycles=cycles-refresh_history[commands%2048];
                    if (window_cycles>max_window) max_window=window_cycles;
                    if (window_cycles>8000000) begin
                        $display("FAIL 2048-refresh window exceeds 64ms: %0d cycles",window_cycles);
                        $finish;
                    end
                end
                refresh_history[commands%2048]=cycles;
                commands=commands+1;
            end
            if ({ras_n,cas_n,we_n}===3'b101) reads=reads+1;
            if ({ras_n,cas_n,we_n}===3'b100) writes=writes+1;
            if (cycles-last_refresh>4200) begin
                $display("FAIL refresh overdue phase=%0d commands=%0d gap=%0d interval_macro=%0d",
                    phase,commands,cycles-last_refresh,`SELF_REFRESH_INTERVAL);
                $finish;
            end
        end
    end
    initial begin
        $display("REFRESH_CONFIG period_ns=%0d interval_cycles=%0d",`SDR_CLK_PERIOD,`SELF_REFRESH_INTERVAL);
        repeat(16) @(negedge clk);
        rst=0;
        wait(ready===1'b1);
        for (phase=0;phase<4;phase=phase+1) begin
            before_count=commands;
            repeat(2100000) @(negedge clk);
            if (commands-before_count<537) begin
                $display("FAIL insufficient refresh phase=%0d count=%0d",phase,commands-before_count);
                $finish;
            end
            $display("REFRESH_PHASE phase=%0d commands=%0d reads=%0d writes=%0d requests=%0d busy=%b refresh=%b",phase,commands-before_count,reads,writes,requests,busy,refresh);
        end
        if (reads==0 || writes==0) begin
            $display("FAIL traffic did not reach command pins"); $finish;
        end
        if (commands<=2048 || max_window==0) begin
            $display("FAIL missing full retention-window coverage"); $finish;
        end
        $display("SDRAM_REFRESH PASS commands=%0d max_gap_cycles=%0d max_2048_window_cycles=%0d reads=%0d writes=%0d",commands,max_gap,max_window,reads,writes);
        $finish;
    end
    initial begin #100000000; $display("FAIL timeout"); $finish; end
endmodule
