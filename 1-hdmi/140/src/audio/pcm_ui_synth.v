`timescale 1ns/1ps
/*
 *114 UI selection speaker-adaptation candidate.
 * Selection:784.012Hz G5,160ms,64 phase positions from a17-entry quarter wave.
 * Q7 gain:5.33ms attack,body until40ms,120ms release; one mono DSP inference.
 * Retrigger preserves phase/current gain. Confirmation750/1125Hz is unchanged.
 * SD toggle3FF,focus pixel-domain toggles,cancel and confirmation priority stay.
 * Bridge already streams zero PCM at48kHz while idle; no added noise/DC pilot.
 * A speaker's auto-mute/wake time is external and still needs a board test.
 * TF and WAV files are not used by this synthesizer.
 */
module pcm_ui_synth #(parameter FOCUS_EN=0)(
  input  wire        clk_pixel,
  input  wire        rst_n,          // video 域复位(= rst_pix_n)
  input  wire        a48_strobe,     // 唯一 48kHz 节拍(从动消费)
  input  wire        ev_sel_tg,      // SD 域 toggle: 菜单焦点实际变化
  input  wire        ev_ok_tg,       // SD 域 toggle: 菜单确认进主题
  input wire focus_sel_tg,focus_ok_tg,
  input  wire        cancel,         // 音乐接管(wav_req) = 掐灭+吞未决事件
  output wire        act,            // 音效窗口电平(含静隙)
  output wire signed [15:0] sample_l,
  output wire signed [15:0] sample_r
);
  // 定宽 localparam(勿对 parameter 做位选择/表达式截宽 —— TD elaborate 坑)
  localparam [19:0] INC_SEL = 20'd17127;   //784.012Hz @48kHz
  localparam [19:0] INC_OK1 = 20'd16384;   // 750 Hz @48kHz(确认首段独立常数: a3_02 起与选择解耦——曾共用 INC_SEL, 选择改 900Hz 被 oracle TB 逮住)
  localparam [19:0] INC_OK2 = 20'd24576;   // 1125 Hz @48kHz
  localparam [12:0] SEL_LAST = 13'd7679;   //7680 samples,160ms
  localparam [12:0] OK1_LAST = 13'd2207;   // 2208(46ms)
  localparam [12:0] GAP_LAST = 13'd191;    // 192(4ms 静隙)
  localparam [12:0] OK2_LAST = 13'd3263;   // 3264(68ms)

  localparam [2:0] S_IDLE=3'd0, S_SEL=3'd1, S_OK1=3'd2, S_GAP=3'd3, S_OK2=3'd4;

  function signed [15:0] sine16;
    input [3:0] k;
    case (k)
      4'd0:  sine16 = 16'sd0;      4'd1:  sine16 = 16'sd11480;
      4'd2:  sine16 = 16'sd21213;  4'd3:  sine16 = 16'sd27717;
      4'd4:  sine16 = 16'sd30000;  4'd5:  sine16 = 16'sd27717;
      4'd6:  sine16 = 16'sd21213;  4'd7:  sine16 = 16'sd11480;
      4'd8:  sine16 = 16'sd0;      4'd9:  sine16 = -16'sd11480;
      4'd10: sine16 = -16'sd21213; 4'd11: sine16 = -16'sd27717;
      4'd12: sine16 = -16'sd30000; 4'd13: sine16 = -16'sd27717;
      4'd14: sine16 = -16'sd21213; default: sine16 = -16'sd11480;
    endcase
  endfunction


  // 114:64 phase positions, represented by a seventeen-entry quarter wave.
  function signed [15:0] select_sine;
    input [5:0] k;reg [4:0] idx;reg [14:0] mag;
    begin
      idx=k[4] ? 5'd16-{1'b0,k[3:0]}:{1'b0,k[3:0]};
      case(idx)
        5'd0:mag=15'd0;
        5'd1:mag=15'd2941;
        5'd2:mag=15'd5853;
        5'd3:mag=15'd8709;
        5'd4:mag=15'd11481;
        5'd5:mag=15'd14142;
        5'd6:mag=15'd16667;
        5'd7:mag=15'd19032;
        5'd8:mag=15'd21213;
        5'd9:mag=15'd23190;
        5'd10:mag=15'd24944;
        5'd11:mag=15'd26458;
        5'd12:mag=15'd27716;
        5'd13:mag=15'd28708;
        5'd14:mag=15'd29424;
        5'd15:mag=15'd29856;
        5'd16:mag=15'd30000;

        default:mag=15'd0;
      endcase
      select_sine=k[5] ? -$signed({1'b0,mag}):$signed({1'b0,mag});
    end
  endfunction
  reg [7:0] select_gain;
  reg [5:0] select_decay;
  // One shared mono gain multiply; no stereo duplicate and no wave RAM.
  wire signed [24:0] select_product=select_sine(phase[19:14]) * $signed({1'b0,select_gain});
  wire signed [15:0] select_sample=select_product >>> 7;

  // 分段移位包络(算术右移; 负数 floor 与生成器 Python >> 一致)
  function signed [15:0] shift_amp;
    input signed [15:0] s; input [2:0] k;
    shift_amp = s >>> k;
  endfunction

  // ---- 事件 CDC: 3FF(2 同步 + 1 沿历史); 沿 = 同步值 != 历史 ----
  reg focus_sel_h,focus_ok_h;
  reg sel_s1, sel_s2, sel_h, ok_s1, ok_s2, ok_h;
  reg [2:0]  state;
  reg [12:0] pos;
  reg [19:0] phase;

  wire ev_ok     = ((ok_s2  != ok_h) || (FOCUS_EN && focus_ok_tg!=focus_ok_h))  && !cancel;
  wire ev_sel    = ((sel_s2 != sel_h) || (FOCUS_EN && focus_sel_tg!=focus_sel_h)) && !cancel;
  wire ev_sel_go = ev_sel && ((state==S_IDLE) || (state==S_SEL));  // 确认窗口不被选择打断

  // Focus events already belong to this pixel clock; no XOR of unrelated CDC levels.
  always @(posedge clk_pixel or negedge rst_n)
    if(!rst_n)begin focus_sel_h<=0;focus_ok_h<=0;end
    else begin focus_sel_h<=focus_sel_tg;focus_ok_h<=focus_ok_tg;end
  always @(posedge clk_pixel or negedge rst_n) begin
    if (!rst_n) begin
      sel_s1<=1'b0; sel_s2<=1'b0; sel_h<=1'b0;
      ok_s1<=1'b0;  ok_s2<=1'b0;  ok_h<=1'b0;
      state<=S_IDLE; pos<=13'd0; phase<=20'd0;select_gain<=0;select_decay<=0;
    end else begin
      sel_s1 <= ev_sel_tg; sel_s2 <= sel_s1; sel_h <= sel_s2;
      ok_s1  <= ev_ok_tg;  ok_s2  <= ok_s1;  ok_h  <= ok_s2;
      if (cancel) begin
        state <= S_IDLE;select_gain<=0;select_decay<=0; // 音乐接管: 掐灭+吞未决沿
      end else if (ev_ok) begin
        state <= S_OK1; pos <= 13'd0; phase <= 20'd0;select_gain<=0;select_decay<=0;   // 确认: 替换一切在播
      end else if (ev_sel_go) begin
        state <= S_SEL;pos<=0;select_decay<=0;
        if(state!=S_SEL)begin phase<=0;select_gain<=0;end   // 选择: 空闲/选择在播时(重)开
      end else if (a48_strobe && (state != S_IDLE)) begin
        case (state)
          S_SEL: begin
            phase<=phase+INC_SEL;pos<=pos+1'b1;
            //5.33ms attack,40ms body boundary,120ms linear release.
            if(pos<13'd256)begin
              select_decay<=0;
              if(pos[0] && select_gain<128)select_gain<=select_gain+1'b1;
            end else if(pos<13'd1920)begin select_gain<=128;select_decay<=0;end
            else if(select_decay==44)begin
              select_decay<=0;if(select_gain!=0)select_gain<=select_gain-1'b1;
            end else select_decay<=select_decay+1'b1;
            if(pos==SEL_LAST)begin state<=S_IDLE;select_gain<=0;end
          end
          S_OK1: begin phase <= phase + INC_OK1; pos <= pos + 13'd1;
                       if (pos == OK1_LAST) begin state <= S_GAP; pos <= 13'd0; end end
          S_GAP: begin pos <= pos + 13'd1;      // 静隙: 相位冻结
                       if (pos == GAP_LAST) begin state <= S_OK2; pos <= 13'd0; phase <= 20'd0; end end
          S_OK2: begin phase <= phase + INC_OK2; pos <= pos + 13'd1;
                       if (pos == OK2_LAST) state <= S_IDLE; end
          default: state <= S_IDLE;
        endcase
      end
    end
  end

  // ---- 包络调度(阈值表: 最后一个 <= pos 的档位生效; 与生成器 SEG_* 一致) ----
  // a1_02 响度修正: 峰 k=0 -> 30000(<<6 打包后 -12.8dBFS; 阈值骨架不变)
  wire [2:0] k_sel = (pos<13'd144)  ? 3'd2 : (pos<13'd432)  ? 3'd1 :
                     (pos<13'd1152) ? 3'd0 : (pos<13'd2016) ? 3'd1 : 3'd2;
  wire [2:0] k_ok1 = (pos<13'd144)  ? 3'd2 : (pos<13'd288)  ? 3'd1 :
                     (pos<13'd768)  ? 3'd0 : (pos<13'd1152) ? 3'd1 : 3'd2;
  wire [2:0] k_ok2 = (pos<13'd144)  ? 3'd2 : (pos<13'd288)  ? 3'd1 :
                     (pos<13'd960)  ? 3'd0 : (pos<13'd1472) ? 3'd1 :
                     (pos<13'd2048) ? 3'd2 : 3'd3;
  wire [2:0] k_eff = (state==S_SEL) ? k_sel : (state==S_OK1) ? k_ok1 : k_ok2;

  wire signed [15:0] tone_env = shift_amp(sine16(phase[19:16]), k_eff);

  assign act      = (state != S_IDLE);
  assign sample_l = (state==S_GAP) ? 16'sd0 : (state==S_SEL) ? select_sample:tone_env;
  assign sample_r = sample_l;
endmodule

// Menu entry sound uses the same 48 kHz tick as the existing UI effects.
module menu_ink_pcm(input wire clk,rst_n,sample_tick,enable,input wire [7:0] age,
                    output wire active,output wire signed [15:0] sample);
    wire drop=enable && age>=8'd13 && age<8'd33;
    wire wind=enable && age>=8'd67 && age<8'd145;
    reg [15:0] phase;
    reg [14:0] random_bits;
    reg signed [10:0] air;
    wire [7:0] zig=phase[14] ? ~phase[13:6]:phase[13:6];
    wire signed [9:0] drop_triangle=phase[15] ? -$signed({2'b00,zig}):$signed({2'b00,zig});
    wire signed [15:0] drop_full={{3{drop_triangle[9]}},drop_triangle,3'b000};
    wire signed [10:0] wind_input=random_bits[0] ? 11'sd384:-11'sd384;
    wire signed [15:0] wind_full={{4{air[10]}},air,1'b0};
    assign active=drop || wind;
    assign sample=drop ? (age<8'd17 ? drop_full:age<8'd22 ? drop_full>>>1:
                           age<8'd27 ? drop_full>>>2:drop_full>>>4):
                  wind ? ((age<8'd77 || age>=8'd135) ? wind_full>>>2:wind_full):16'sd0;
    always @(posedge clk or negedge rst_n) begin
        if(!rst_n) begin phase<=0;random_bits<=15'h1635;air<=0;end
        else if(sample_tick) begin
            phase<=drop ? phase+(age<8'd17 ? 16'd607:age<8'd22 ? 16'd477:16'd381):16'd0;
            random_bits<={random_bits[13:0],random_bits[14]^random_bits[13]};
            air<=wind ? air-(air>>>4)+(wind_input>>>4):11'sd0;
        end
    end
endmodule
