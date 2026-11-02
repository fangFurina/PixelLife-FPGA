/*********************************************************************
 * hdmi_av_encoder.v -- 数据岛/视频前导物理层 + 样本乒乓缓冲 + 包类型调度
 *
 * 46-S3 符号层切分: 包**内容**生成(ACR/采样包/InfoFrame/Null 的字节布局,
 * 含 ACR N/CTS 参数化与编译期断言)已整体迁出至 hdmi_audio_packets.v ——
 * 本模块只剩: 样本乒乓双缓冲(收集/待发组) -> ptype 调度(ACR 优先/采样/IF/
 * Null, psel 每行 6 槽) -> u_packets 取内容 -> u_packet 打包 -> TMDS。
 *
 * ★ 改像素时钟(分辨率/帧率/色深)必须重算 CTS: 128·fS = f_TMDS·N/CTS。
 *   N/CTS 由 CLK_KHZ/SAMPLE_KHZ 推导且有编译期断言, 见 hdmi_audio_packets.v;
 *   本模块不再持有任何 ACR 常数。
 * ★ 数据岛槽位是隐式契约: psel 每行 6 槽(hpos[4:0]==9, 809..969);
 *   data_guard 808~809/1002~1003, data_preamble 800~807, data_period 810~1001;
 *   视频前导在 vpos<600 行发(本工程 vpos 在行消隐 hpos≈840 提前翻转, 与
 *   07 工程不可混用)。
 *********************************************************************/
module hdmi_av_encoder(
 input wire clk_pixel,input wire rst_n,input wire [23:0] rgb,
 input wire hs,input wire vs,input wire de,input wire [10:0] hpos,input wire [10:0] vpos,
 input wire sample_strobe,input wire signed [15:0] sample_l,input wire signed [15:0] sample_r,
 input wire aud_boost,   // 52-S3: blip 窗口电平(桥来, 直通 u_packets 单源响度位移; 不进乒乓缓冲)
 output wire [9:0] tmds_r,output wire [9:0] tmds_g,output wire [9:0] tmds_b,
 output reg [7:0] debug_packet_type);
 wire reset=~rst_n;
 // ==== 音频样本乒乓双缓冲（修复 ACR 抢占/发送与采样同拍竞争导致的样本乱序丢失）====
 // 组A/组B 各存 4 个立体声样本；src 指向"待发组"（已满、等待 psel 消费），
 // 收集永远写组[~src]。组满即冻结，消费后切换。同拍"凑满+消费"用 fill_now 仲裁。
 reg src;                       // 待发组: 0=A 1=B
 reg full_a, full_b;            // 组满标志
 reg [1:0] sidx;                // 收集组内写指针
 reg ready;                     // 组[src] 有效待发
 reg [5:0] acnt; reg acr_due;
 reg [15:0] a_l0,a_l1,a_l2,a_l3,a_r0,a_r1,a_r2,a_r3;
 reg [15:0] b_l0,b_l1,b_l2,b_l3,b_r0,b_r1,b_r2,b_r3;
 wire psel=(hpos>=11'd809 && hpos<=11'd969 && hpos[4:0]==5'd9);
 wire consume_acr=psel && acr_due;
 wire consume_audio=psel && !acr_due && ready;
 wire fill_now=sample_strobe && (sidx==2'd3);            // 本拍收集组凑满
 wire other_full=src==1'b0 ? full_b : full_a;            // 收集组(=组[~src])满标志
 always @(posedge clk_pixel or negedge rst_n) begin
  if(!rst_n) begin src<=0;full_a<=0;full_b<=0;sidx<=0;ready<=0;acnt<=0;acr_due<=0;
   a_l0<=0;a_l1<=0;a_l2<=0;a_l3<=0;a_r0<=0;a_r1<=0;a_r2<=0;a_r3<=0;
   b_l0<=0;b_l1<=0;b_l2<=0;b_l3<=0;b_r0<=0;b_r1<=0;b_r2<=0;b_r3<=0;
  end else begin
   // ---- 消费（psel 拍决定包类型；样本已由 ptype 块锁存到 p_l*/p_r*）----
   if(consume_audio) begin
    if(src==1'b0) full_a<=1'b0; else full_b<=1'b0;
    // 切换到收集组（若它已满或本拍恰好凑满），无缝续发
    if(other_full || fill_now) begin src<=~src; ready<=1'b1; sidx<=2'd0; end
    else ready<=1'b0;
   end
   if(consume_acr) acr_due<=0;
   // ---- 采样写入收集组（组[~src]；组满且未切走时丢样本，理论不会发生：满组等待期<26us<<83us）----
   if(sample_strobe && !other_full) begin
    if(src==1'b0) begin // 收集组=B
     case(sidx)
      2'd0:begin b_l0<=sample_l;b_r0<=sample_r;end
      2'd1:begin b_l1<=sample_l;b_r1<=sample_r;end
      2'd2:begin b_l2<=sample_l;b_r2<=sample_r;end
      default:begin b_l3<=sample_l;b_r3<=sample_r;end
     endcase
     if(sidx==2'd3) full_b<=1'b1;
    end else begin      // 收集组=A
     case(sidx)
      2'd0:begin a_l0<=sample_l;a_r0<=sample_r;end
      2'd1:begin a_l1<=sample_l;a_r1<=sample_r;end
      2'd2:begin a_l2<=sample_l;a_r2<=sample_r;end
      default:begin a_l3<=sample_l;a_r3<=sample_r;end
     endcase
     if(sidx==2'd3) full_a<=1'b1;
    end
    if(sidx==2'd3) sidx<=2'd0; else sidx<=sidx+2'd1;
    // 凑满且当前无待发组 → 本组立即成为待发组
    if(sidx==2'd3 && !ready && !consume_audio) begin src<=~src; ready<=1'b1; end
   end
   if(sample_strobe) begin
    if(acnt==47)begin acnt<=0;acr_due<=1;end else acnt<=acnt+1'b1;
   end
  end
 end
 reg info_sent;reg [7:0] ptype;
 reg [15:0] p_l0,p_l1,p_l2,p_l3,p_r0,p_r1,p_r2,p_r3;
 always @(posedge clk_pixel or negedge rst_n) begin
  if(!rst_n) begin ptype<=0;debug_packet_type<=0;info_sent<=0;
   p_l0<=0;p_l1<=0;p_l2<=0;p_l3<=0;p_r0<=0;p_r1<=0;p_r2<=0;p_r3<=0;
  end else begin
   if(hpos==0&&vpos==0) info_sent<=0;
   if(psel) begin
    if(acr_due) begin ptype<=8'h01;debug_packet_type<=8'h01;end
    else if(ready) begin ptype<=8'h02;debug_packet_type<=8'h02;
     // 锁存待发组（组[src]）
     if(src==1'b0) begin
      p_l0<=a_l0;p_l1<=a_l1;p_l2<=a_l2;p_l3<=a_l3;
      p_r0<=a_r0;p_r1<=a_r1;p_r2<=a_r2;p_r3<=a_r3;
     end else begin
      p_l0<=b_l0;p_l1<=b_l1;p_l2<=b_l2;p_l3<=b_l3;
      p_r0<=b_r0;p_r1<=b_r1;p_r2<=b_r2;p_r3<=b_r3;
     end
    end else if(!info_sent) begin ptype<=8'h84;debug_packet_type<=8'h84;info_sent<=1;end
    else begin ptype<=0;debug_packet_type<=0;end
   end
  end
 end
 // 46-S3: 包内容生成整体外移(u_packets); 采样包/InfoFrame/ACR 字节布局见该文件头
 // Volume x64: 16bit sine <<6 into the 24bit sample field -> ~22.9% FS (-13dBFS).
 // 52-S3: aud_boost=1 的样本(blip)改走 BLIP_BOOST 位移(<<8 默认, +12dB)。
 reg [7:0] frame_counter;
 wire [23:0] header;wire [55:0] sub0,sub1,sub2,sub3;
 hdmi_audio_packets u_packets(frame_counter,p_l0,p_r0,p_l1,p_r1,p_l2,p_r2,p_l3,p_r3,ptype,aud_boost,header,sub0,sub1,sub2,sub3);
 wire data_period=(hpos>=810&&hpos<1002);
 wire data_guard=(hpos>=808&&hpos<810)||(hpos>=1002&&hpos<1004);
 wire data_preamble=(hpos>=800&&hpos<808);
 // 12/13工程时序链的 vpos 在行消隐 hpos≈840 处提前翻转（color_bar 的 v_cnt 在 h_cnt==H_FP-1 递增），
 // 故 hpos≥1046 时 vpos 已是"即将开始的行"号：视频前导应在该行有效（vpos<600）时发出。
 // （07 工程 vpos 在行尾翻转，对应判据 vpos<599||vpos==627，两者不可混用）
 wire next_line_active=(vpos<600);
 wire video_preamble=next_line_active&&hpos>=1046&&hpos<1054;
 wire video_guard=next_line_active&&hpos>=1054;
 wire [4:0] packet_counter;wire [8:0] packet_data;
 hdmi_packet_assembler u_packet(clk_pixel,reset,data_period,header,sub0,sub1,sub2,sub3,packet_data,packet_counter);
 always @(posedge clk_pixel or negedge rst_n)
  if(!rst_n) frame_counter<=0;
  else if(data_period && packet_counter==5'd31 && ptype==8'h02)
   frame_counter <= (frame_counter >= 8'd188) ? (frame_counter - 8'd188) : (frame_counter + 8'd4);
 reg [2:0] mode;reg [5:0] control_data;reg [11:0] island_data;
 always @* begin
  if(data_guard)mode=4;else if(data_period)mode=3;else if(video_guard)mode=2;else if(de)mode=1;else mode=0;
  control_data={{1'b0,data_preamble},{1'b0,video_preamble|data_preamble},{vs,hs}};
  island_data[11:4]=packet_data[8:1];island_data[3]=(hpos!=0);island_data[2]=packet_data[0];island_data[1:0]={vs,hs};
 end
 hdmi_tmds_channel #(.CN(2)) u_r(clk_pixel,rgb[23:16],island_data[11:8],control_data[5:4],mode,tmds_r);
 hdmi_tmds_channel #(.CN(1)) u_g(clk_pixel,rgb[15:8],island_data[7:4],control_data[3:2],mode,tmds_g);
 hdmi_tmds_channel #(.CN(0)) u_b(clk_pixel,rgb[7:0],island_data[3:0],control_data[1:0],mode,tmds_b);
endmodule