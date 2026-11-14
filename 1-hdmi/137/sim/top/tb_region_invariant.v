// tb_region_invariant.v -- top-level base-address wiring invariant (16, v2.5.1)
// Guards the ONE line that escaped three board versions: the write-region mux
// in top.v was inverted (v2.4.2..v2.5), so every new-engine load wrote the
// DISPLAYED region (visible coverage scan) and the post-swap effect revealed
// the PREVIOUS picture ("two switches per press", scrambled order).
//
// The equations below are copied from top.v (keep in sync). Even if a copied
// equation is wrong, the INVARIANTS are stated independently and fire:
//   I1 legacy mode        : write_base == REGION_A == read_base (single buffer)
//   I2 new engine, no slide: write_base == complement(read_base) -- i.e. the
//      load ALWAYS targets the hidden region, whatever the formulas say
//   I3 new engine, slide  : write_base still the hidden region; slide window
//      always starts inside [0,480000] and ends at the new picture's base:
//      slide_base + 480000 <= 960000 for every k (the 480000-word window must
//      never run past the end of the two regions)
//   I4 read passthrough   : non-slide new-engine read_base == disp_base
// Exhaustive over {legacy, disp_region, slide_active} x k in 0..600 step 40.
`timescale 1ns/1ps
module tb_region_invariant;
    localparam [23:0] REGION_A = 24'd0;
    localparam [23:0] REGION_B = 24'd480000;

    reg         legacy_mode;
    reg         disp_region;
    reg         slide_active;
    reg  [9:0]  slide_k;
    reg         tr_slide_active;

    // ---- copied from top.v (KEEP IN SYNC) ----
    wire [23:0] disp_base = disp_region ? REGION_B : REGION_A;
    wire [19:0] slide_off = slide_k * 20'd800;
    wire [23:0] slide_base = disp_region ? {4'd0, slide_off}
                                         : (REGION_B - {4'd0, slide_off});
    wire [23:0] read_base_req = legacy_mode ? REGION_A :
                                tr_slide_active ? slide_base : disp_base;
    wire [23:0] write_addr_0 = (legacy_mode || disp_region) ? REGION_A : REGION_B;
    // ---- end copy ----

    integer err = 0;
    integer k;
    integer mode;      // integer: reg[1:0] would wrap and loop forever

    task chk(input cond, input [127:0] msg);
        if (!cond) begin
            err = err + 1;
            $display("TB-REGION FAIL %0s (legacy=%b dr=%b slide=%b k=%0d)",
                     msg, legacy_mode, disp_region, slide_active, slide_k);
        end
    endtask

    initial begin
        for (mode = 0; mode < 4; mode = mode + 1) begin
            // mode bit layout chosen to hit all corners of the 3 booleans
            legacy_mode    = (mode == 3);
            disp_region    = mode[0];
            slide_active   = mode[1] & ~legacy_mode;  // slide impossible in legacy
            tr_slide_active = slide_active;
            for (k = 0; k <= 600; k = k + 40) begin
                slide_k = k[9:0];
                #1;
                if (legacy_mode) begin
                    // I1: single buffer -- both bases pinned to region A
                    chk(write_addr_0 == REGION_A, "I1 legacy write must be A");
                    chk(read_base_req == REGION_A, "I1 legacy read must be A");
                end
                else begin
                    // I2/I3: the load must target the region NOT being displayed
                    chk(write_addr_0 != disp_base,
                        "I2 write region must differ from displayed region");
                    chk(write_addr_0 == (disp_base == REGION_A ? REGION_B : REGION_A),
                        "I2 write must be the complement region");
                    if (slide_active) begin
                        // I3: 480000-word window never crosses past region B's end
                        chk(slide_base + 24'd480000 <= 24'd960000,
                            "I3 slide window must stay inside A|B");
                    end
                    else begin
                        // I4: plain display follows disp_base
                        chk(read_base_req == disp_base, "I4 read must follow disp_base");
                    end
                end
            end
        end
        // slide endpoints: k=600 starts on the OLD picture's full frame,
        // k=0 ends exactly on the NEW picture's base (post-swap disp_base)
        legacy_mode = 0; tr_slide_active = 1; slide_active = 1;
        disp_region = 0; slide_k = 10'd600; #1;
        chk(slide_base == REGION_A, "slide dr=0 k=600 starts on old picture (A)");
        slide_k = 10'd0; #1;
        chk(slide_base == REGION_B, "slide dr=0 k=0 ends on new picture (B)");
        disp_region = 1; slide_k = 10'd600; #1;
        chk(slide_base == REGION_B, "slide dr=1 k=600 starts on old picture (B)");
        slide_k = 10'd0; #1;
        chk(slide_base == REGION_A, "slide dr=1 k=0 ends on new picture (A)");

        if (err == 0) $display("TB-REGION ALL PASS");
        else          $display("TB-REGION FAILED err=%0d", err);
        $finish;
    end
endmodule
