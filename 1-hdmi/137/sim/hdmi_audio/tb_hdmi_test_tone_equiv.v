// tb_hdmi_test_tone_equiv.v -- 92_a1_01 A1: narrowed 12-bit 48kHz accumulator
// vs frozen 32-bit reference, bit-exact.
//
// Reference module hdmi_test_tone_ref = verbatim pre-change production body
// (only the module name differs). Production src/hdmi_audio/hdmi_test_tone.v
// carries the narrowed mod-2500 domain.
//
// Acceptance (per 92 plan card round-1 review):
//  1) per-tick inductive invariants: old_acc % 16000 == 0,
//     old_acc == 16000 * new_acc, new_acc < 2500 -- the infinite-time argument
//     (running one joint period is only empirical evidence, not proof).
//  2) free-run >= 2 full joint periods (2 x 40000 ticks; 2500-tick beat
//     period x 16 phase periods), wrap ticks included.
//  3) mid-run async reset at: wrap-adjacent state, active strobe tick,
//     arbitrary tick; equivalence continues after re-release.
//  4) all checks sampled on negedge clk (after non-blocking updates settle).
`timescale 1ns/1ps
module tb_hdmi_test_tone_equiv;
 reg clk = 1'b0;
 reg rst_n = 1'b0;
 wire strobe_r; wire signed [15:0] l_r, r_r;
 wire strobe_n; wire signed [15:0] l_n, r_n;

 hdmi_test_tone_ref u_old(
   .clk(clk), .rst_n(rst_n),
   .sample_strobe(strobe_r), .sample_l(l_r), .sample_r(r_r));
 hdmi_test_tone u_new(
   .clk(clk), .rst_n(rst_n),
   .sample_strobe(strobe_n), .sample_l(l_n), .sample_r(r_n));

 always #12.5 clk = ~clk;   // 40 MHz

 integer errors = 0;
 integer checked_ticks = 0;
 integer strobe_count = 0;

 // per-tick checker -- negedge sampling only (NBA already settled)
 task check_now; begin
   checked_ticks = checked_ticks + 1;
   if (u_old.sample_acc % 32'd16000 !== 32'd0) begin
     errors = errors + 1;
     $display("FAIL t=%0t old_acc not multiple of 16000: %0d", $time, u_old.sample_acc);
   end
   if ((u_old.sample_acc / 32'd16000) !== {20'd0, u_new.sample_acc}) begin
     errors = errors + 1;
     $display("FAIL t=%0t invariant broken: old=%0d != 16000*new=%0d",
              $time, u_old.sample_acc, u_new.sample_acc);
   end
   if (u_new.sample_acc >= 12'd2500) begin
     errors = errors + 1;
     $display("FAIL t=%0t new_acc out of domain: %0d >= 2500", $time, u_new.sample_acc);
   end
   if (u_old.sample_acc >= 32'd40000000) begin
     errors = errors + 1;   // reference runaway (>=2500*16000); legal pre-wrap states are 2497..2499 * 16000
     $display("FAIL t=%0t old_acc runaway: %0d", $time, u_old.sample_acc);
   end
   if (strobe_r !== strobe_n) begin
     errors = errors + 1;
     $display("FAIL t=%0t strobe mismatch: old=%b new=%b", $time, strobe_r, strobe_n);
   end
   if (l_r !== l_n || r_r !== r_n) begin
     errors = errors + 1;
     $display("FAIL t=%0t sample mismatch: old=%0d/%0d new=%0d/%0d",
              $time, l_r, r_r, l_n, r_n);
   end
   if (u_old.phase !== u_new.phase) begin
     errors = errors + 1;
     $display("FAIL t=%0t phase mismatch: old=%0d new=%0d",
              $time, u_old.phase, u_new.phase);
   end
   if (strobe_n === 1'b1) strobe_count = strobe_count + 1;
 end endtask

 always @(negedge clk) if (rst_n) check_now;

 // wait (negedge-settled) until the narrowed accumulator reaches a state
 task wait_new_acc(input [11:0] val); begin
   @(negedge clk);
   while (rst_n && u_new.sample_acc !== val) @(negedge clk);
 end endtask

 // drop rst_n asynchronously between edges, hold 3 ticks, verify both DUTs
 // sit at the reset state, then re-release
 integer reset_scenarios = 0;
 task do_async_reset; begin
   #1 rst_n = 1'b0;                       // async assert, not edge-aligned
   repeat (3) @(negedge clk);
   if (u_old.sample_acc !== 32'd0 || u_new.sample_acc !== 12'd0 ||
       u_old.phase !== 6'd0      || u_new.phase !== 6'd0      ||
       strobe_r !== 1'b0         || strobe_n !== 1'b0         ||
       l_r !== 16'sd0            || l_n !== 16'sd0) begin
     errors = errors + 1;
     $display("FAIL t=%0t reset-state mismatch: old acc=%0d ph=%0d s=%b l=%0d | new acc=%0d ph=%0d s=%b l=%0d",
              $time, u_old.sample_acc, u_old.phase, strobe_r, l_r,
              u_new.sample_acc, u_new.phase, strobe_n, l_n);
   end
   @(negedge clk);
   #1 rst_n = 1'b1;                       // async release between edges
   reset_scenarios = reset_scenarios + 1;
 end endtask

 initial begin : main
   // power-on reset
   repeat (5) @(negedge clk);
   rst_n = 1'b1;

   // (2) free run 100000 ticks = 2.5 joint periods (wrap ticks included)
   repeat (100000) @(negedge clk);

   // (3a) wrap-adjacent reset: state 2496 -> next tick would wrap
   wait_new_acc(12'd2496);
   do_async_reset;
   repeat (45000) @(negedge clk);         // > 1 joint period after release

   // (3b) reset while strobe output is high
   @(negedge clk);
   while (strobe_n !== 1'b1) @(negedge clk);
   do_async_reset;
   repeat (45000) @(negedge clk);

   // (3c) arbitrary-tick reset
   repeat (7077) @(negedge clk);
   do_async_reset;
   repeat (45000) @(negedge clk);

   if (errors == 0)
     $display("TB_HDMI_TEST_TONE_EQUIV ALL PASS errors=0 checked_ticks=%0d strobes=%0d reset_scenarios=%0d",
              checked_ticks, strobe_count, reset_scenarios);
   else
     $display("TB_HDMI_TEST_TONE_EQUIV FAILED errors=%0d checked_ticks=%0d strobes=%0d reset_scenarios=%0d",
              errors, checked_ticks, strobe_count, reset_scenarios);
   $finish;
 end

 initial begin : watchdog
   #60000000;   // 60 ms >> worst-case sequence length (~24 ms)
   $display("TB_HDMI_TEST_TONE_EQUIV FAILED TIMEOUT");
   $finish;
 end
endmodule

// ---------------------------------------------------------------------------
// hdmi_test_tone_ref -- frozen pre-92_a1_01 production body (2026-10-03,
// verbatim from the 91_a3_03 finalized tree; only the module name changed).
// 32-bit fractional accumulator: step 48000, threshold 39952000, wrap 40000000.
// ---------------------------------------------------------------------------
module hdmi_test_tone_ref(
 input wire clk, input wire rst_n,
 output reg sample_strobe,
 output reg signed [15:0] sample_l,
 output reg signed [15:0] sample_r
);
 reg [31:0] sample_acc;
 reg [5:0] phase;
 function signed [15:0] sine48;
  input [5:0] k;
  begin
   case(k)
    6'd0:sine48=0;        6'd1:sine48=3916;   6'd2:sine48=7765;
    6'd3:sine48=11480;    6'd4:sine48=15000;  6'd5:sine48=18263;
    6'd6:sine48=21213;    6'd7:sine48=23801;  6'd8:sine48=25981;
    6'd9:sine48=27716;    6'd10:sine48=28978; 6'd11:sine48=29743;
    6'd12:sine48=30000;   6'd13:sine48=29743; 6'd14:sine48=28978;
    6'd15:sine48=27716;   6'd16:sine48=25981; 6'd17:sine48=23801;
    6'd18:sine48=21213;   6'd19:sine48=18263; 6'd20:sine48=15000;
    6'd21:sine48=11480;   6'd22:sine48=7765;  6'd23:sine48=3916;
    6'd24:sine48=0;       6'd25:sine48=-3916; 6'd26:sine48=-7765;
    6'd27:sine48=-11480;  6'd28:sine48=-15000;6'd29:sine48=-18263;
    6'd30:sine48=-21213;  6'd31:sine48=-23801;6'd32:sine48=-25981;
    6'd33:sine48=-27716;  6'd34:sine48=-28978;6'd35:sine48=-29743;
    6'd36:sine48=-30000;  6'd37:sine48=-29743;6'd38:sine48=-28978;
    6'd39:sine48=-27716;  6'd40:sine48=-25981;6'd41:sine48=-23801;
    6'd42:sine48=-21213;  6'd43:sine48=-18263;6'd44:sine48=-15000;
    6'd45:sine48=-11480;  6'd46:sine48=-7765; 6'd47:sine48=-3916;
    default:sine48=0;
   endcase
  end
 endfunction
 always @(posedge clk or negedge rst_n) begin
  if(!rst_n) begin sample_acc<=0;sample_strobe<=0;phase<=0;sample_l<=0;sample_r<=0;end
  else begin
   sample_strobe<=0;
   if(sample_acc >= 32'd39952000) begin
     sample_acc <= sample_acc + 32'd48000 - 32'd40000000;
     sample_strobe<=1;
     sample_l<=sine48(phase); sample_r<=sine48(phase);
     if(phase==6'd47) phase<=0; else phase<=phase+1'b1;
   end else sample_acc<=sample_acc+32'd48000;
  end
 end
endmodule
