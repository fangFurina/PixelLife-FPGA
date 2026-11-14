// Pin-only stand-in for the embedded physical memory primitive. The actual
// encrypted controller is simulated. These tests check commands/stream counts,
// not stored pixel values or analog retention.
module EG_PHY_SDRAM_2M_32 (
    input clk,ras_n,cas_n,we_n,cs_n,cke,
    input [10:0] addr, input [1:0] ba,
    input dm0,dm1,dm2,dm3,
    inout [31:0] dq
);
endmodule
