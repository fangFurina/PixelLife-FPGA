// tb_grid_mask.v -- unit TB for grid_mask v2.5.2 (scattered mosaic, no phase)
// Static-point checks + permutation check:
//   P1 key permutation: over all 300 (row,col) cells, key = row_s*20+col_s
//      hits every value 0..299 exactly once (no cell never-lit / double-lit)
//   S1 exact /40 + key math: probe cell centers, black decision == key>=cnt
//   S2 polarity: cnt=0 -> all black; cnt=300 -> all lit (active high window)
//   S3 threshold boundary: cell with key==cnt-1 lit, key==cnt black
//   S4 DE gating: blanking never repainted
`timescale 1ns/1ps
module tb_grid_mask;
    reg clk = 1'b0;
    reg rst_n = 1'b0;
    reg hs_in, vs_in, de_in;
    reg [10:0] hpos_in, vpos_in;
    reg [23:0] rgb_in;
    wire [23:0] rgb_out;
    wire hs_out, vs_out, de_out;
    wire [10:0] hpos_out, vpos_out;

    reg        active = 1'b0;
    reg [8:0]  cnt = 9'd0;

    grid_mask dut (
        .clk_pixel(clk), .rst_n(rst_n),
        .active(active), .cnt(cnt),
        .rgb_in(rgb_in), .hs_in(hs_in), .vs_in(vs_in), .de_in(de_in),
        .hpos_in(hpos_in), .vpos_in(vpos_in),
        .rgb_out(rgb_out), .hs_out(hs_out), .vs_out(vs_out), .de_out(de_out),
        .hpos_out(hpos_out), .vpos_out(vpos_out)
    );

    always #12.5 clk = ~clk;   // 40 MHz

    integer err = 0;

    // drive a static position, hold for the 2-stage pipeline
    task drive(input [10:0] hp, input [10:0] vp, input din_de);
        begin
            @(negedge clk);
            hpos_in = hp; vpos_in = vp; de_in = din_de;
            hs_in = 1'b0; vs_in = 1'b0;
            rgb_in = 24'h5A5A5A;
            @(negedge clk);
            rgb_in = 24'h5A5A5A;
            @(negedge clk);
            rgb_in = 24'h5A5A5A;
        end
    endtask

    task check(input [23:0] exp, input [127:0] tag);
        begin
            @(negedge clk);
            #1;
            if (rgb_out !== exp) begin
                err = err + 1;
                $display("TB-GRID FAIL %0s hp=%0d vp=%0d out=%h exp=%h",
                         tag, hpos_in, vpos_in, rgb_out, exp);
            end
        end
    endtask

    // reference key function (v2.5.3: both scrambles): key =
    // ((col*7)%20)*15 + (row*7)%15. P1 asserts the 300-distinct-keys
    // permutation property independently.
    function [8:0] key_of(input [3:0] row, input [4:0] col);
        reg [3:0] rs; reg [4:0] cs;
        begin
            rs = (row * 7) % 15;
            cs = (col * 7) % 20;
            key_of = cs * 15 + rs;
        end
    endfunction

    // P1: permutation check via 300-bit seen map
    reg [299:0] seen;
    integer r, c, i;
    reg [8:0] k;
    initial begin
        seen = 300'b0;
        for (r = 0; r < 15; r = r + 1)
            for (c = 0; c < 20; c = c + 1) begin
                k = key_of(r[3:0], c[4:0]);
                if (seen[k]) begin
                    err = err + 1;
                    $display("TB-GRID FAIL P1 duplicate key=%0d at r=%0d c=%0d", k, r, c);
                end
                seen[k] = 1'b1;
            end
        if (seen !== {300{1'b1}}) begin
            err = err + 1;
            $display("TB-GRID FAIL P1 not all keys covered");
        end
    end

    initial begin
        repeat (10) @(posedge clk);
        rst_n = 1'b1;
        repeat (4) @(posedge clk);

        // S2: cnt=0 -> every cell black (swap beat); cnt=300 -> all lit
        active = 1'b1; cnt = 9'd0;
        drive(11'd420, 11'd220, 1'b1);   // cell row5 col10 (center of grid)
        check(24'd0, "S2 cnt=0 all black");
        cnt = 9'd300;
        drive(11'd420, 11'd220, 1'b1);
        check(24'h5A5A5A, "S2 cnt=300 all lit");

        // S1/S3: pick two cells with known keys, sweep cnt across them
        // cell A: row=5,col=10 -> col_s=70%20=10 -> key = 10*15+5 = 155
        // cell B: row=0,col=0  -> key = 0
        cnt = 9'd155;
        drive(11'd420, 11'd220, 1'b1);   // cell A key=155: 155>=155 -> black
        check(24'd0, "S3 key==cnt black");
        drive(11'd20, 11'd20, 1'b1);     // cell B key=0: 0>=155 false -> lit
        check(24'h5A5A5A, "S3 key<cnt lit");
        cnt = 9'd156;
        drive(11'd420, 11'd220, 1'b1);   // 155>=156 false -> lit
        check(24'h5A5A5A, "S3 key==cnt-1 lit");

        // S1: sampled grid centers, compare against key_of reference
        for (i = 0; i < 24; i = i + 1) begin
            r = (i*5) % 15;
            c = (i*7) % 20;
            cnt = 9'd1 + 9'd13 * i;      // sweep threshold
            drive(11'd40*c + 11'd20, 11'd40*r + 11'd20, 1'b1);
            if (key_of(r[3:0], c[4:0]) >= cnt)
                check(24'd0, "S1 ref black");
            else
                check(24'h5A5A5A, "S1 ref lit");
        end

        // S4: blanking never repainted even with mask fully active
        active = 1'b1; cnt = 9'd0;
        drive(11'd1000, 11'd20, 1'b0);   // hpos 1000 outside DE
        check(24'h5A5A5A, "S4 blanking passes");
        // inactive: passes
        active = 1'b0;
        drive(11'd420, 11'd220, 1'b1);
        check(24'h5A5A5A, "inactive passes");

        if (err == 0) $display("TB-GRID ALL PASS");
        else          $display("TB-GRID FAILED err=%0d", err);
        $finish;
    end

    initial begin
        #1_000_000;
        $display("TB-GRID TIMEOUT err=%0d", err);
        $finish;
    end
endmodule
