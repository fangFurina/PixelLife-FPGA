// tb_slide_base.v -- math check for the bidirectional slide read-base formula
// in top.v (v2.4.3). The RTL expression is duplicated here; keep in sync.
//
// Slide shows ONE continuous 480000-word window [base, base+480000) each frame;
// screen row r reads word base + r*800. Region semantics:
//   word w in [0,480000)       -> region A row  w/800      (A rows 0..599)
//   word w in [480000,960000)  -> region B row (w-480000)/800
//
// disp_region=0 (old picture in A, new in B): base = 480000 - k*800, k:600->0
//   required: r <  k -> A row (600-k+r)   (bottom k rows of the OLD picture)
//             r >= k -> B row (r-k)       (top 600-k rows of the NEW picture)
// disp_region=1 (old picture in B, new in A): base = k*800, k:600->0
//   required: r < 600-k -> A row (k+r)          (bottom rows of the NEW picture
//                                                appear from the screen TOP)
//             r >= 600-k -> B row (k+r-600)     (upper rows of the OLD picture
//                                                sink toward the screen BOTTOM)
// Both directions start at k=600 on a full old frame and end at k=0 on a full
// new frame whose base equals the post-swap disp_base (seamless).
`timescale 1ns/1ps
module tb_slide_base;
    localparam [23:0] REGION_A = 24'd0;
    localparam [23:0] REGION_B = 24'd480000;

    // RTL expression duplicated from top.v (keep in sync)
    function [23:0] slide_base(input disp_region, input [9:0] k);
        reg [31:0] off;
        begin
            off = k * 800;
            slide_base = disp_region ? off[23:0] : (24'd480000 - off[23:0]);
        end
    endfunction

    integer k, r, w, err;
    integer exp_row, exp_region;   // 0=A 1=B

    initial begin
        err = 0;
        // direction 0: old in A, new pushes in from bottom
        for (k = 0; k <= 600; k = k + 40) begin
            for (r = 0; r < 600; r = r + 37) begin   // sampled rows
                w = slide_base(1'b0, k[9:0]) + r*800;
                if (r < k) begin
                    exp_region = 0;
                    exp_row = 600 - k + r;
                end else begin
                    exp_region = 1;
                    exp_row = r - k;
                end
                if ((exp_region == 0 && (w >= 480000 || w/800 != exp_row)) ||
                    (exp_region == 1 && (w < 480000 || (w-480000)/800 != exp_row))) begin
                    err = err + 1;
                    $display("SLIDE0 FAIL k=%0d r=%0d w=%0d exp=%0d/%0d", k, r, w, exp_region, exp_row);
                end
            end
        end
        // direction 1: old in B, new pushes in from top
        for (k = 0; k <= 600; k = k + 40) begin
            for (r = 0; r < 600; r = r + 37) begin
                w = slide_base(1'b1, k[9:0]) + r*800;
                if (r < 600 - k) begin
                    exp_region = 0;
                    exp_row = k + r;
                end else begin
                    exp_region = 1;
                    exp_row = k + r - 600;
                end
                if ((exp_region == 0 && (w >= 480000 || w/800 != exp_row)) ||
                    (exp_region == 1 && (w < 480000 || (w-480000)/800 != exp_row))) begin
                    err = err + 1;
                    $display("SLIDE1 FAIL k=%0d r=%0d w=%0d exp=%0d/%0d", k, r, w, exp_region, exp_row);
                end
            end
        end
        // seamlessness: k=600 starts on a full old frame, k=0 lands exactly on
        // the post-swap display base
        if (slide_base(1'b0, 10'd600) !== REGION_A) begin err = err + 1; $display("SLIDE0 START FAIL"); end
        if (slide_base(1'b0, 10'd0)   !== REGION_B) begin err = err + 1; $display("SLIDE0 END FAIL"); end
        if (slide_base(1'b1, 10'd600) !== REGION_B) begin err = err + 1; $display("SLIDE1 START FAIL"); end
        if (slide_base(1'b1, 10'd0)   !== REGION_A) begin err = err + 1; $display("SLIDE1 END FAIL"); end

        if (err == 0) $display("TB-SLIDEBASE ALL PASS");
        else          $display("TB-SLIDEBASE FAILED err=%0d", err);
        $finish;
    end
endmodule
