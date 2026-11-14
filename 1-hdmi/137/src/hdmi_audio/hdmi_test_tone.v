// 48kHz 双声道测试音：40MHz 分数累加器，精确平均 48kHz，48 点正弦 = 1kHz
// 峰值 ±30000（约 -0.8dBFS），下载/上电复位释放后自动持续运行
// 92_a1_01 等价缩位：GCD(48000,40000000)=16000，原 32 位域 {步长48000,阈值39952000,模40000000}
// 整除 16000 -> 12 位域 {步长3,阈值2497,模2500}；比较行为同构，输出节拍/样本/相位逐拍不变
// （等价证明=tb_hdmi_test_tone_equiv：归纳不变量 old==16000*new & new<2500 每拍断言+异步复位场景）
module hdmi_test_tone(
 input wire clk, input wire rst_n,
 output reg sample_strobe,
 output reg signed [15:0] sample_l,
 output reg signed [15:0] sample_r
);
 reg [11:0] sample_acc;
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
   if(sample_acc >= 12'd2497) begin
     sample_acc <= sample_acc + 12'd3 - 12'd2500;
     sample_strobe<=1;
     sample_l<=sine48(phase); sample_r<=sine48(phase);
     if(phase==6'd47) phase<=0; else phase<=phase+1'b1;
   end else sample_acc<=sample_acc+12'd3;
  end
 end
endmodule
