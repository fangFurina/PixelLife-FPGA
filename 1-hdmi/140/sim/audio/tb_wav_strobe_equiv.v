`timescale 1ns/1ps
// Equivalence with four-state controls and driven (0/1) internal strobes.
module tb_wav_strobe_equiv;
  reg ui, wav, tone, ctr;
  wire old_mux = ui ? tone : wav ? ctr : tone;
  wire flat_mux = (ui | ~wav) ? tone : ctr;
  integer i, j, k, l;
  function value;
    input integer n;
    case(n) 0:value=0; 1:value=1; 2:value=1'bx; 3:value=1'bz; endcase
  endfunction
  initial begin
    for(i=0;i<4;i=i+1) for(j=0;j<4;j=j+1)
      for(k=0;k<2;k=k+1) for(l=0;l<2;l=l+1) begin
        ui=value(i); wav=value(j); tone=value(k); ctr=value(l); #1;
        if(old_mux !== flat_mux) $fatal(1,"FAIL strobe mux equivalence");
      end
    $display("STROBE_MUX_EQUIV PASS 64 control/strobe combinations");
    $finish;
  end
endmodule
