`timescale 1ns/1ps
// PXAN v1 header/descriptor validation. This component is not yet connected
// to the production loader. A descriptor pulse is provisional: consumers may
// only publish it after header_accept and payload CRC verification.
module animation_header_guard(
  input wire clk,rst,file_start,byte_valid,file_done,
  input wire [7:0] byte_data,
  input wire [31:0] file_size,
  input wire [1:0] expected_theme,
  output reg header_accept,descriptor_strobe,
  output reg [7:0] error,
  output reg [2:0] descriptor_index,
  output reg [7:0] pixel_kind,
  output reg [15:0] src_width,src_height,view_width,view_height,frame_count,palette_count,
  output reg [31:0] pixel_offset,pixel_bytes,row_stride,frame_bytes,palette_offset,palette_bytes,
  output reg [15:0] default_x,default_y,
  output reg [15:0] ticks,
  output reg [31:0] total_bytes,schedule_offset,schedule_bytes,payload_crc
);
  reg active;
  reg [9:0] offset;
  reg [63:0] magic;
  reg [15:0] version,header_size,fps_num,fps_den,canvas_w,canvas_h,output_w,output_h;
  reg [7:0] theme,layers,flags,z,reserved;
  reg [15:0] schedule_stride,descriptor_offset,channel;
  reg [31:0] supplied_size,previous_end;
  reg [1:0] supplied_theme;
  reg [2:0] seen;
  wire in_descriptor=offset>=128 && offset<448;
  wire [2:0] current_descriptor=(offset-10'd128)>>6;
  wire [5:0] field=offset[5:0];
  wire [32:0] pixel_end={1'b0,pixel_offset}+{1'b0,pixel_bytes};
  wire [32:0] palette_end={1'b0,palette_offset}+{1'b0,palette_bytes};
  wire [32:0] schedule_end={1'b0,schedule_offset}+{1'b0,schedule_bytes};
  // Untrusted header values are multiplied without narrowing. The accepted
  // geometry guarantees narrow addresses only AFTER these checks pass.
  wire [47:0] frame_product=row_stride*src_height;
  wire [47:0] pixels_product=frame_bytes*frame_count;
  wire [31:0] expected_stride=(pixel_kind==1 || pixel_kind==3) ? {16'd0,src_width} :
                                      ({16'd0,src_width}+32'd3)>>2;
  wire [31:0] expected_schedule={16'd0,ticks}*{16'd0,schedule_stride};
  wire bad_global=version!=1 || header_size!=512 || theme>2 ||
      theme!={6'd0,supplied_theme} || layers<1 || layers>5 || fps_num!=15 || fps_den!=1 ||
      ticks<1 || ticks>512 || canvas_w!=640 || canvas_h!=480 || output_w!=800 || output_h!=600 ||
      descriptor_offset!=128 || schedule_stride!={5'd0,layers,3'd0};
  wire bad_size=total_bytes!=supplied_size || total_bytes<512 ||
      total_bytes>32'd2366464 || total_bytes[1:0]!=0 || schedule_offset<512 ||
      schedule_offset[7:0]!=0 || schedule_end>{1'b0,total_bytes} ||
      schedule_bytes!=expected_schedule;
  wire bad_geometry=(pixel_kind!=1 && pixel_kind!=2 && pixel_kind!=3) || flags!=0 || reserved!=0 ||
      z!={5'd0,current_descriptor} || channel!={13'd0,current_descriptor} ||
      src_width<1 || src_width>640 || src_height<1 || src_height>480 ||
      view_width<1 || view_width>640 || view_height<1 || view_height>480 ||
      frame_count<1 || frame_count>512 ||
      ({1'b0,default_x}+{1'b0,view_width})>17'd640 ||
      ({1'b0,default_y}+{1'b0,view_height})>17'd480;
  wire bad_layout=row_stride!=expected_stride || frame_product!={16'd0,frame_bytes} ||
      pixels_product!={16'd0,pixel_bytes} || pixel_offset<512 || pixel_offset[7:0]!=0 ||
      pixel_end>{1'b0,total_bytes} || palette_offset<512 || palette_offset[7:0]!=0 ||
      palette_end>{1'b0,total_bytes};
  wire bad_palette=palette_count!=(pixel_kind==3 ? 16'd512 : pixel_kind==1 ? 16'd256 : 16'd4) ||
      palette_bytes!={14'd0,palette_count,2'b0};
  wire bad_overlap={1'b0,pixel_offset}<{1'b0,previous_end} ||
      {1'b0,palette_offset}<pixel_end || palette_end>{1'b0,schedule_offset};
  always @(posedge clk or posedge rst)begin
    if(rst)begin
      active<=0;offset<=0;magic<=0;header_accept<=0;descriptor_strobe<=0;error<=0;
      version<=0;header_size<=0;theme<=0;layers<=0;fps_num<=0;fps_den<=0;ticks<=0;
      canvas_w<=0;canvas_h<=0;output_w<=0;output_h<=0;total_bytes<=0;
      schedule_offset<=0;schedule_bytes<=0;schedule_stride<=0;descriptor_offset<=0;payload_crc<=0;
      supplied_size<=0;supplied_theme<=0;previous_end<=512;seen<=0;descriptor_index<=0;
      pixel_kind<=0;flags<=0;z<=0;reserved<=0;src_width<=0;src_height<=0;view_width<=0;view_height<=0;
      pixel_offset<=0;pixel_bytes<=0;row_stride<=0;frame_bytes<=0;frame_count<=0;palette_count<=0;
      palette_offset<=0;palette_bytes<=0;default_x<=0;default_y<=0;channel<=0;
    end else begin
      header_accept<=0;descriptor_strobe<=0;
      if(file_start)begin
        active<=1;offset<=0;magic<=0;error<=0;seen<=0;previous_end<=512;
        supplied_size<=file_size;supplied_theme<=expected_theme;
      end else if(active)begin
        if(file_done && !(byte_valid && offset==511))begin active<=0;if(error==0)error<=8'h88;end
        else if(byte_valid)begin
          offset<=offset+1'b1;
          if(offset<8)magic<={magic[55:0],byte_data};
          case(offset)
            8:version[7:0]<=byte_data;9:version[15:8]<=byte_data;
            10:header_size[7:0]<=byte_data;11:header_size[15:8]<=byte_data;
            12:theme<=byte_data;13:layers<=byte_data;
            14:fps_num[7:0]<=byte_data;15:fps_num[15:8]<=byte_data;
            16:fps_den[7:0]<=byte_data;17:fps_den[15:8]<=byte_data;
            18:ticks[7:0]<=byte_data;19:ticks[15:8]<=byte_data;
            20:canvas_w[7:0]<=byte_data;21:canvas_w[15:8]<=byte_data;
            22:canvas_h[7:0]<=byte_data;23:canvas_h[15:8]<=byte_data;
            24:output_w[7:0]<=byte_data;25:output_w[15:8]<=byte_data;
            26:output_h[7:0]<=byte_data;27:output_h[15:8]<=byte_data;
            28:total_bytes[7:0]<=byte_data;29:total_bytes[15:8]<=byte_data;
            30:total_bytes[23:16]<=byte_data;31:total_bytes[31:24]<=byte_data;
            32:schedule_offset[7:0]<=byte_data;33:schedule_offset[15:8]<=byte_data;
            34:schedule_offset[23:16]<=byte_data;35:schedule_offset[31:24]<=byte_data;
            36:schedule_bytes[7:0]<=byte_data;37:schedule_bytes[15:8]<=byte_data;
            38:schedule_bytes[23:16]<=byte_data;39:schedule_bytes[31:24]<=byte_data;
            40:schedule_stride[7:0]<=byte_data;41:schedule_stride[15:8]<=byte_data;
            42:descriptor_offset[7:0]<=byte_data;43:descriptor_offset[15:8]<=byte_data;
            44:payload_crc[7:0]<=byte_data;45:payload_crc[15:8]<=byte_data;
            46:payload_crc[23:16]<=byte_data;47:payload_crc[31:24]<=byte_data;
          endcase
          if(offset==127 && error==0)begin
            if(magic!=64'h5058414e30303031)error<=8'h81;
            else if(bad_global)error<=8'h82;
            else if(bad_size)error<=8'h83;
          end
          if(in_descriptor)begin
            case(field)
              0:pixel_kind<=byte_data;1:flags<=byte_data;2:z<=byte_data;3:reserved<=byte_data;
              4:src_width[7:0]<=byte_data;5:src_width[15:8]<=byte_data;
              6:src_height[7:0]<=byte_data;7:src_height[15:8]<=byte_data;
              8:view_width[7:0]<=byte_data;9:view_width[15:8]<=byte_data;
              10:view_height[7:0]<=byte_data;11:view_height[15:8]<=byte_data;
              12:pixel_offset[7:0]<=byte_data;13:pixel_offset[15:8]<=byte_data;
              14:pixel_offset[23:16]<=byte_data;15:pixel_offset[31:24]<=byte_data;
              16:pixel_bytes[7:0]<=byte_data;17:pixel_bytes[15:8]<=byte_data;
              18:pixel_bytes[23:16]<=byte_data;19:pixel_bytes[31:24]<=byte_data;
              20:row_stride[7:0]<=byte_data;21:row_stride[15:8]<=byte_data;
              22:row_stride[23:16]<=byte_data;23:row_stride[31:24]<=byte_data;
              24:frame_bytes[7:0]<=byte_data;25:frame_bytes[15:8]<=byte_data;
              26:frame_bytes[23:16]<=byte_data;27:frame_bytes[31:24]<=byte_data;
              28:frame_count[7:0]<=byte_data;29:frame_count[15:8]<=byte_data;
              30:palette_count[7:0]<=byte_data;31:palette_count[15:8]<=byte_data;
              32:palette_offset[7:0]<=byte_data;33:palette_offset[15:8]<=byte_data;
              34:palette_offset[23:16]<=byte_data;35:palette_offset[31:24]<=byte_data;
              36:palette_bytes[7:0]<=byte_data;37:palette_bytes[15:8]<=byte_data;
              38:palette_bytes[23:16]<=byte_data;39:palette_bytes[31:24]<=byte_data;
              40:default_x[7:0]<=byte_data;41:default_x[15:8]<=byte_data;
              42:default_y[7:0]<=byte_data;43:default_y[15:8]<=byte_data;
              44:channel[7:0]<=byte_data;45:channel[15:8]<=byte_data;
            endcase
            if(field==63 && current_descriptor<layers && error==0)begin
              if(bad_geometry)error<=8'h84;
              else if(bad_layout)error<=8'h85;
              else if(bad_palette)error<=8'h86;
              else if(bad_overlap)error<=8'h87;
              else begin
                descriptor_index<=current_descriptor;descriptor_strobe<=1;
                seen<=seen+1'b1;previous_end<=palette_end[31:0];
              end
            end
          end
          if(offset==511)begin
            active<=0;
            if(error==0 && seen==layers)header_accept<=1;
            else if(error==0)error<=8'h88;
          end
        end
      end
    end
  end
endmodule

// GENERATED from the approved PXAN T2 packet. Direct port case + registered
// output is required for TD block-ROM extraction. First 512 bytes only.
module night_contract_rom(input wire clk,input wire [9:0] addr,output reg [7:0] data);
  always @(posedge clk)case(addr)
    10'd0:data<=8'h50;
    10'd1:data<=8'h58;
    10'd2:data<=8'h42;
    10'd3:data<=8'h4F;
    10'd4:data<=8'h4F;
    10'd5:data<=8'h54;
    10'd6:data<=8'h31;
    10'd7:data<=8'h37;
    10'd8:data<=8'h02;
    10'd9:data<=8'h00;
    10'd10:data<=8'h00;
    10'd11:data<=8'h00;
    10'd12:data<=8'h20;
    10'd13:data<=8'h03;
    10'd14:data<=8'h00;
    10'd15:data<=8'h00;
    10'd16:data<=8'h58;
    10'd17:data<=8'h02;
    10'd18:data<=8'h00;
    10'd19:data<=8'h00;
    10'd20:data<=8'h6D;
    10'd21:data<=8'h00;
    10'd22:data<=8'h00;
    10'd23:data<=8'h00;
    10'd24:data<=8'h1E;
    10'd25:data<=8'h00;
    10'd26:data<=8'h00;
    10'd27:data<=8'h00;
    10'd28:data<=8'h80;
    10'd29:data<=8'hBB;
    10'd30:data<=8'h00;
    10'd31:data<=8'h00;
    10'd32:data<=8'hC0;
    10'd33:data<=8'h4B;
    10'd34:data<=8'h03;
    10'd35:data<=8'h00;
    10'd36:data<=8'h80;
    10'd37:data<=8'h00;
    10'd38:data<=8'h00;
    10'd39:data<=8'h00;
    10'd40:data<=8'h00;
    10'd41:data<=8'h01;
    10'd42:data<=8'h00;
    10'd43:data<=8'h00;
    10'd44:data<=8'h00;
    10'd45:data<=8'hB5;
    10'd46:data<=8'h01;
    10'd47:data<=8'h00;
    10'd48:data<=8'h00;
    10'd49:data<=8'h08;
    10'd50:data<=8'h05;
    10'd51:data<=8'h00;
    10'd52:data<=8'h00;
    10'd53:data<=8'h70;
    10'd54:data<=8'h21;
    10'd55:data<=8'h00;
    10'd56:data<=8'hE9;
    10'd57:data<=8'h84;
    10'd58:data<=8'h3C;
    10'd59:data<=8'h73;
    10'd60:data<=8'h00;
    10'd61:data<=8'h00;
    10'd62:data<=8'h00;
    10'd63:data<=8'h00;
    10'd64:data<=8'h00;
    10'd65:data<=8'h00;
    10'd66:data<=8'h00;
    10'd67:data<=8'h00;
    10'd68:data<=8'h00;
    10'd69:data<=8'h00;
    10'd70:data<=8'h00;
    10'd71:data<=8'h00;
    10'd72:data<=8'h00;
    10'd73:data<=8'h00;
    10'd74:data<=8'h00;
    10'd75:data<=8'h00;
    10'd76:data<=8'h00;
    10'd77:data<=8'h00;
    10'd78:data<=8'h00;
    10'd79:data<=8'h00;
    10'd80:data<=8'h00;
    10'd81:data<=8'h00;
    10'd82:data<=8'h00;
    10'd83:data<=8'h00;
    10'd84:data<=8'h00;
    10'd85:data<=8'h00;
    10'd86:data<=8'h00;
    10'd87:data<=8'h00;
    10'd88:data<=8'h00;
    10'd89:data<=8'h00;
    10'd90:data<=8'h00;
    10'd91:data<=8'h00;
    10'd92:data<=8'h00;
    10'd93:data<=8'h00;
    10'd94:data<=8'h00;
    10'd95:data<=8'h00;
    10'd96:data<=8'h00;
    10'd97:data<=8'h00;
    10'd98:data<=8'h00;
    10'd99:data<=8'h00;
    10'd100:data<=8'h00;
    10'd101:data<=8'h00;
    10'd102:data<=8'h00;
    10'd103:data<=8'h00;
    10'd104:data<=8'h00;
    10'd105:data<=8'h00;
    10'd106:data<=8'h00;
    10'd107:data<=8'h00;
    10'd108:data<=8'h00;
    10'd109:data<=8'h00;
    10'd110:data<=8'h00;
    10'd111:data<=8'h00;
    10'd112:data<=8'h00;
    10'd113:data<=8'h00;
    10'd114:data<=8'h00;
    10'd115:data<=8'h00;
    10'd116:data<=8'h00;
    10'd117:data<=8'h00;
    10'd118:data<=8'h00;
    10'd119:data<=8'h00;
    10'd120:data<=8'h00;
    10'd121:data<=8'h00;
    10'd122:data<=8'h00;
    10'd123:data<=8'h00;
    10'd124:data<=8'h00;
    10'd125:data<=8'h00;
    10'd126:data<=8'h00;
    10'd127:data<=8'h00;
    10'd128:data<=8'h00;
    10'd129:data<=8'h00;
    10'd130:data<=8'h00;
    10'd131:data<=8'h00;
    10'd132:data<=8'h00;
    10'd133:data<=8'h00;
    10'd134:data<=8'h00;
    10'd135:data<=8'h00;
    10'd136:data<=8'h00;
    10'd137:data<=8'h00;
    10'd138:data<=8'h00;
    10'd139:data<=8'h00;
    10'd140:data<=8'h00;
    10'd141:data<=8'h00;
    10'd142:data<=8'h00;
    10'd143:data<=8'h00;
    10'd144:data<=8'h00;
    10'd145:data<=8'h00;
    10'd146:data<=8'h00;
    10'd147:data<=8'h00;
    10'd148:data<=8'h00;
    10'd149:data<=8'h00;
    10'd150:data<=8'h00;
    10'd151:data<=8'h00;
    10'd152:data<=8'h00;
    10'd153:data<=8'h00;
    10'd154:data<=8'h00;
    10'd155:data<=8'h00;
    10'd156:data<=8'h00;
    10'd157:data<=8'h00;
    10'd158:data<=8'h00;
    10'd159:data<=8'h00;
    10'd160:data<=8'h00;
    10'd161:data<=8'h00;
    10'd162:data<=8'h00;
    10'd163:data<=8'h00;
    10'd164:data<=8'h00;
    10'd165:data<=8'h00;
    10'd166:data<=8'h00;
    10'd167:data<=8'h00;
    10'd168:data<=8'h00;
    10'd169:data<=8'h00;
    10'd170:data<=8'h00;
    10'd171:data<=8'h00;
    10'd172:data<=8'h00;
    10'd173:data<=8'h00;
    10'd174:data<=8'h00;
    10'd175:data<=8'h00;
    10'd176:data<=8'h00;
    10'd177:data<=8'h00;
    10'd178:data<=8'h00;
    10'd179:data<=8'h00;
    10'd180:data<=8'h00;
    10'd181:data<=8'h00;
    10'd182:data<=8'h00;
    10'd183:data<=8'h00;
    10'd184:data<=8'h00;
    10'd185:data<=8'h00;
    10'd186:data<=8'h00;
    10'd187:data<=8'h00;
    10'd188:data<=8'h00;
    10'd189:data<=8'h00;
    10'd190:data<=8'h00;
    10'd191:data<=8'h00;
    10'd192:data<=8'h00;
    10'd193:data<=8'h00;
    10'd194:data<=8'h00;
    10'd195:data<=8'h00;
    10'd196:data<=8'h00;
    10'd197:data<=8'h00;
    10'd198:data<=8'h00;
    10'd199:data<=8'h00;
    10'd200:data<=8'h00;
    10'd201:data<=8'h00;
    10'd202:data<=8'h00;
    10'd203:data<=8'h00;
    10'd204:data<=8'h00;
    10'd205:data<=8'h00;
    10'd206:data<=8'h00;
    10'd207:data<=8'h00;
    10'd208:data<=8'h00;
    10'd209:data<=8'h00;
    10'd210:data<=8'h00;
    10'd211:data<=8'h00;
    10'd212:data<=8'h00;
    10'd213:data<=8'h00;
    10'd214:data<=8'h00;
    10'd215:data<=8'h00;
    10'd216:data<=8'h00;
    10'd217:data<=8'h00;
    10'd218:data<=8'h00;
    10'd219:data<=8'h00;
    10'd220:data<=8'h00;
    10'd221:data<=8'h00;
    10'd222:data<=8'h00;
    10'd223:data<=8'h00;
    10'd224:data<=8'h00;
    10'd225:data<=8'h00;
    10'd226:data<=8'h00;
    10'd227:data<=8'h00;
    10'd228:data<=8'h00;
    10'd229:data<=8'h00;
    10'd230:data<=8'h00;
    10'd231:data<=8'h00;
    10'd232:data<=8'h00;
    10'd233:data<=8'h00;
    10'd234:data<=8'h00;
    10'd235:data<=8'h00;
    10'd236:data<=8'h00;
    10'd237:data<=8'h00;
    10'd238:data<=8'h00;
    10'd239:data<=8'h00;
    10'd240:data<=8'h00;
    10'd241:data<=8'h00;
    10'd242:data<=8'h00;
    10'd243:data<=8'h00;
    10'd244:data<=8'h00;
    10'd245:data<=8'h00;
    10'd246:data<=8'h00;
    10'd247:data<=8'h00;
    10'd248:data<=8'h00;
    10'd249:data<=8'h00;
    10'd250:data<=8'h00;
    10'd251:data<=8'h00;
    10'd252:data<=8'h00;
    10'd253:data<=8'h00;
    10'd254:data<=8'h00;
    10'd255:data<=8'h00;
    10'd256:data<=8'h00;
    10'd257:data<=8'h00;
    10'd258:data<=8'h00;
    10'd259:data<=8'h00;
    10'd260:data<=8'h00;
    10'd261:data<=8'h00;
    10'd262:data<=8'h00;
    10'd263:data<=8'h00;
    10'd264:data<=8'h00;
    10'd265:data<=8'h00;
    10'd266:data<=8'h00;
    10'd267:data<=8'h00;
    10'd268:data<=8'h00;
    10'd269:data<=8'h00;
    10'd270:data<=8'h00;
    10'd271:data<=8'h00;
    10'd272:data<=8'h50;
    10'd273:data<=8'h58;
    10'd274:data<=8'h41;
    10'd275:data<=8'h4E;
    10'd276:data<=8'h30;
    10'd277:data<=8'h30;
    10'd278:data<=8'h30;
    10'd279:data<=8'h31;
    10'd280:data<=8'h01;
    10'd281:data<=8'h00;
    10'd282:data<=8'h00;
    10'd283:data<=8'h02;
    10'd284:data<=8'h01;
    10'd285:data<=8'h04;
    10'd286:data<=8'h0F;
    10'd287:data<=8'h00;
    10'd288:data<=8'h01;
    10'd289:data<=8'h00;
    10'd290:data<=8'h68;
    10'd291:data<=8'h01;
    10'd292:data<=8'h80;
    10'd293:data<=8'h02;
    10'd294:data<=8'hE0;
    10'd295:data<=8'h01;
    10'd296:data<=8'h20;
    10'd297:data<=8'h03;
    10'd298:data<=8'h58;
    10'd299:data<=8'h02;
    10'd300:data<=8'h00;
    10'd301:data<=8'hAE;
    10'd302:data<=8'h23;
    10'd303:data<=8'h00;
    10'd304:data<=8'h00;
    10'd305:data<=8'h81;
    10'd306:data<=8'h23;
    10'd307:data<=8'h00;
    10'd308:data<=8'h00;
    10'd309:data<=8'h2D;
    10'd310:data<=8'h00;
    10'd311:data<=8'h00;
    10'd312:data<=8'h20;
    10'd313:data<=8'h00;
    10'd314:data<=8'h80;
    10'd315:data<=8'h00;
    10'd316:data<=8'h2B;
    10'd317:data<=8'hFC;
    10'd318:data<=8'hBD;
    10'd319:data<=8'h63;
    10'd320:data<=8'hFB;
    10'd321:data<=8'h31;
    10'd322:data<=8'hC3;
    10'd323:data<=8'h76;
    10'd324:data<=8'hBC;
    10'd325:data<=8'hA2;
    10'd326:data<=8'h2B;
    10'd327:data<=8'h59;
    10'd328:data<=8'hC4;
    10'd329:data<=8'h5E;
    10'd330:data<=8'h6F;
    10'd331:data<=8'h02;
    10'd332:data<=8'hBC;
    10'd333:data<=8'h4B;
    10'd334:data<=8'h7F;
    10'd335:data<=8'hAB;
    10'd336:data<=8'hA3;
    10'd337:data<=8'h1A;
    10'd338:data<=8'h9D;
    10'd339:data<=8'hDD;
    10'd340:data<=8'h10;
    10'd341:data<=8'h14;
    10'd342:data<=8'hEB;
    10'd343:data<=8'h1E;
    10'd344:data<=8'h2D;
    10'd345:data<=8'h6D;
    10'd346:data<=8'hED;
    10'd347:data<=8'h90;
    10'd348:data<=8'h24;
    10'd349:data<=8'h06;
    10'd350:data<=8'h81;
    10'd351:data<=8'hA8;
    10'd352:data<=8'h01;
    10'd353:data<=8'h00;
    10'd354:data<=8'h00;
    10'd355:data<=8'h00;
    10'd356:data<=8'hA0;
    10'd357:data<=8'h00;
    10'd358:data<=8'h2C;
    10'd359:data<=8'h00;
    10'd360:data<=8'h00;
    10'd361:data<=8'h01;
    10'd362:data<=8'h46;
    10'd363:data<=8'h00;
    10'd364:data<=8'h00;
    10'd365:data<=8'h02;
    10'd366:data<=8'h00;
    10'd367:data<=8'h00;
    10'd368:data<=8'h00;
    10'd369:data<=8'h39;
    10'd370:data<=8'h03;
    10'd371:data<=8'h00;
    10'd372:data<=8'hA0;
    10'd373:data<=8'h00;
    10'd374:data<=8'h00;
    10'd375:data<=8'h00;
    10'd376:data<=8'h80;
    10'd377:data<=8'h1B;
    10'd378:data<=8'h00;
    10'd379:data<=8'h00;
    10'd380:data<=8'h1E;
    10'd381:data<=8'h00;
    10'd382:data<=8'h00;
    10'd383:data<=8'h01;
    10'd384:data<=8'h00;
    10'd385:data<=8'h3B;
    10'd386:data<=8'h03;
    10'd387:data<=8'h00;
    10'd388:data<=8'h00;
    10'd389:data<=8'h04;
    10'd390:data<=8'h00;
    10'd391:data<=8'h00;
    10'd392:data<=8'h6D;
    10'd393:data<=8'h00;
    10'd394:data<=8'h9A;
    10'd395:data<=8'h01;
    10'd396:data<=8'h00;
    10'd397:data<=8'h00;
    10'd398:data<=8'h00;
    10'd399:data<=8'h00;
    10'd400:data<=8'h03;
    10'd401:data<=8'h00;
    10'd402:data<=8'h01;
    10'd403:data<=8'h00;
    10'd404:data<=8'h48;
    10'd405:data<=8'h01;
    10'd406:data<=8'hB9;
    10'd407:data<=8'h00;
    10'd408:data<=8'h73;
    10'd409:data<=8'h01;
    10'd410:data<=8'h48;
    10'd411:data<=8'h01;
    10'd412:data<=8'h00;
    10'd413:data<=8'h3F;
    10'd414:data<=8'h03;
    10'd415:data<=8'h00;
    10'd416:data<=8'h60;
    10'd417:data<=8'h1C;
    10'd418:data<=8'h0B;
    10'd419:data<=8'h00;
    10'd420:data<=8'h48;
    10'd421:data<=8'h01;
    10'd422:data<=8'h00;
    10'd423:data<=8'h00;
    10'd424:data<=8'h08;
    10'd425:data<=8'hED;
    10'd426:data<=8'h00;
    10'd427:data<=8'h00;
    10'd428:data<=8'h0C;
    10'd429:data<=8'h00;
    10'd430:data<=8'h00;
    10'd431:data<=8'h02;
    10'd432:data<=8'h00;
    10'd433:data<=8'h5C;
    10'd434:data<=8'h0E;
    10'd435:data<=8'h00;
    10'd436:data<=8'h00;
    10'd437:data<=8'h08;
    10'd438:data<=8'h00;
    10'd439:data<=8'h00;
    10'd440:data<=8'h0D;
    10'd441:data<=8'h01;
    10'd442:data<=8'h00;
    10'd443:data<=8'h00;
    10'd444:data<=8'h01;
    10'd445:data<=8'h00;
    10'd446:data<=8'h00;
    10'd447:data<=8'h00;
    10'd448:data<=8'h01;
    10'd449:data<=8'h00;
    10'd450:data<=8'h02;
    10'd451:data<=8'h00;
    10'd452:data<=8'h60;
    10'd453:data<=8'h00;
    10'd454:data<=8'h64;
    10'd455:data<=8'h00;
    10'd456:data<=8'h60;
    10'd457:data<=8'h00;
    10'd458:data<=8'h64;
    10'd459:data<=8'h00;
    10'd460:data<=8'h00;
    10'd461:data<=8'h64;
    10'd462:data<=8'h0E;
    10'd463:data<=8'h00;
    10'd464:data<=8'h00;
    10'd465:data<=8'h84;
    10'd466:data<=8'h03;
    10'd467:data<=8'h00;
    10'd468:data<=8'h60;
    10'd469:data<=8'h00;
    10'd470:data<=8'h00;
    10'd471:data<=8'h00;
    10'd472:data<=8'h80;
    10'd473:data<=8'h25;
    10'd474:data<=8'h00;
    10'd475:data<=8'h00;
    10'd476:data<=8'h18;
    10'd477:data<=8'h00;
    10'd478:data<=8'h00;
    10'd479:data<=8'h01;
    10'd480:data<=8'h00;
    10'd481:data<=8'hE8;
    10'd482:data<=8'h11;
    10'd483:data<=8'h00;
    10'd484:data<=8'h00;
    10'd485:data<=8'h04;
    10'd486:data<=8'h00;
    10'd487:data<=8'h00;
    10'd488:data<=8'h13;
    10'd489:data<=8'h01;
    10'd490:data<=8'h22;
    10'd491:data<=8'h01;
    10'd492:data<=8'h02;
    10'd493:data<=8'h00;
    10'd494:data<=8'h00;
    10'd495:data<=8'h00;
    10'd496:data<=8'h02;
    10'd497:data<=8'h00;
    10'd498:data<=8'h03;
    10'd499:data<=8'h00;
    10'd500:data<=8'h40;
    10'd501:data<=8'h01;
    10'd502:data<=8'hF0;
    10'd503:data<=8'h00;
    10'd504:data<=8'h80;
    10'd505:data<=8'h02;
    10'd506:data<=8'hE0;
    10'd507:data<=8'h01;
    10'd508:data<=8'h00;
    10'd509:data<=8'hEC;
    10'd510:data<=8'h11;
    10'd511:data<=8'h00;
    10'd512:data<=8'h00;
    10'd513:data<=8'h94;
    10'd514:data<=8'h11;
    10'd515:data<=8'h00;
    10'd516:data<=8'h50;
    10'd517:data<=8'h00;
    10'd518:data<=8'h00;
    10'd519:data<=8'h00;
    10'd520:data<=8'h00;
    10'd521:data<=8'h4B;
    10'd522:data<=8'h00;
    10'd523:data<=8'h00;
    10'd524:data<=8'h3C;
    10'd525:data<=8'h00;
    10'd526:data<=8'h04;
    10'd527:data<=8'h00;
    10'd528:data<=8'h00;
    10'd529:data<=8'h80;
    10'd530:data<=8'h23;
    10'd531:data<=8'h00;
    10'd532:data<=8'h10;
    10'd533:data<=8'h00;
    10'd534:data<=8'h00;
    10'd535:data<=8'h00;
    10'd536:data<=8'h00;
    10'd537:data<=8'h00;
    10'd538:data<=8'h00;
    10'd539:data<=8'h00;
    10'd540:data<=8'h03;
    10'd541:data<=8'h00;
    10'd542:data<=8'h00;
    10'd543:data<=8'h00;
    10'd544:data<=8'h50;
    10'd545:data<=8'h58;
    10'd546:data<=8'h41;
    10'd547:data<=8'h4E;
    10'd548:data<=8'h30;
    10'd549:data<=8'h30;
    10'd550:data<=8'h30;
    10'd551:data<=8'h31;
    10'd552:data<=8'h01;
    10'd553:data<=8'h00;
    10'd554:data<=8'h00;
    10'd555:data<=8'h02;
    10'd556:data<=8'h02;
    10'd557:data<=8'h02;
    10'd558:data<=8'h0F;
    10'd559:data<=8'h00;
    10'd560:data<=8'h01;
    10'd561:data<=8'h00;
    10'd562:data<=8'h32;
    10'd563:data<=8'h01;
    10'd564:data<=8'h80;
    10'd565:data<=8'h02;
    10'd566:data<=8'hE0;
    10'd567:data<=8'h01;
    10'd568:data<=8'h20;
    10'd569:data<=8'h03;
    10'd570:data<=8'h58;
    10'd571:data<=8'h02;
    10'd572:data<=8'h20;
    10'd573:data<=8'h06;
    10'd574:data<=8'h1E;
    10'd575:data<=8'h00;
    10'd576:data<=8'h00;
    10'd577:data<=8'hF3;
    10'd578:data<=8'h1D;
    10'd579:data<=8'h00;
    10'd580:data<=8'h20;
    10'd581:data<=8'h13;
    10'd582:data<=8'h00;
    10'd583:data<=8'h00;
    10'd584:data<=8'h10;
    10'd585:data<=8'h00;
    10'd586:data<=8'h80;
    10'd587:data<=8'h00;
    10'd588:data<=8'h88;
    10'd589:data<=8'h00;
    10'd590:data<=8'h95;
    10'd591:data<=8'h17;
    10'd592:data<=8'hE1;
    10'd593:data<=8'h1C;
    10'd594:data<=8'hDB;
    10'd595:data<=8'hDD;
    10'd596:data<=8'hC1;
    10'd597:data<=8'hED;
    10'd598:data<=8'hD8;
    10'd599:data<=8'hD1;
    10'd600:data<=8'h6A;
    10'd601:data<=8'h54;
    10'd602:data<=8'h96;
    10'd603:data<=8'h61;
    10'd604:data<=8'h85;
    10'd605:data<=8'h31;
    10'd606:data<=8'hDA;
    10'd607:data<=8'hE9;
    10'd608:data<=8'h6C;
    10'd609:data<=8'hD0;
    10'd610:data<=8'h69;
    10'd611:data<=8'h53;
    10'd612:data<=8'hE1;
    10'd613:data<=8'h40;
    10'd614:data<=8'h80;
    10'd615:data<=8'h11;
    10'd616:data<=8'hE3;
    10'd617:data<=8'h10;
    10'd618:data<=8'h7D;
    10'd619:data<=8'hC3;
    10'd620:data<=8'hD2;
    10'd621:data<=8'hB8;
    10'd622:data<=8'hEC;
    10'd623:data<=8'hC4;
    10'd624:data<=8'h01;
    10'd625:data<=8'h00;
    10'd626:data<=8'h00;
    10'd627:data<=8'h00;
    10'd628:data<=8'h78;
    10'd629:data<=8'h01;
    10'd630:data<=8'h18;
    10'd631:data<=8'h01;
    10'd632:data<=8'h78;
    10'd633:data<=8'h01;
    10'd634:data<=8'h18;
    10'd635:data<=8'h01;
    10'd636:data<=8'h00;
    10'd637:data<=8'h02;
    10'd638:data<=8'h00;
    10'd639:data<=8'h00;
    10'd640:data<=8'h40;
    10'd641:data<=8'h4F;
    10'd642:data<=8'h1B;
    10'd643:data<=8'h00;
    10'd644:data<=8'h78;
    10'd645:data<=8'h01;
    10'd646:data<=8'h00;
    10'd647:data<=8'h00;
    10'd648:data<=8'h40;
    10'd649:data<=8'h9B;
    10'd650:data<=8'h01;
    10'd651:data<=8'h00;
    10'd652:data<=8'h11;
    10'd653:data<=8'h00;
    10'd654:data<=8'h00;
    10'd655:data<=8'h01;
    10'd656:data<=8'h00;
    10'd657:data<=8'h52;
    10'd658:data<=8'h1B;
    10'd659:data<=8'h00;
    10'd660:data<=8'h00;
    10'd661:data<=8'h04;
    10'd662:data<=8'h00;
    10'd663:data<=8'h00;
    10'd664:data<=8'hCA;
    10'd665:data<=8'h00;
    10'd666:data<=8'h36;
    10'd667:data<=8'h00;
    10'd668:data<=8'h00;
    10'd669:data<=8'h00;
    10'd670:data<=8'h00;
    10'd671:data<=8'h00;
    10'd672:data<=8'h01;
    10'd673:data<=8'h00;
    10'd674:data<=8'h01;
    10'd675:data<=8'h00;
    10'd676:data<=8'h7A;
    10'd677:data<=8'h00;
    10'd678:data<=8'h52;
    10'd679:data<=8'h00;
    10'd680:data<=8'h7A;
    10'd681:data<=8'h00;
    10'd682:data<=8'h52;
    10'd683:data<=8'h00;
    10'd684:data<=8'h00;
    10'd685:data<=8'h56;
    10'd686:data<=8'h1B;
    10'd687:data<=8'h00;
    10'd688:data<=8'h54;
    10'd689:data<=8'h98;
    10'd690:data<=8'h02;
    10'd691:data<=8'h00;
    10'd692:data<=8'h7A;
    10'd693:data<=8'h00;
    10'd694:data<=8'h00;
    10'd695:data<=8'h00;
    10'd696:data<=8'h14;
    10'd697:data<=8'h27;
    10'd698:data<=8'h00;
    10'd699:data<=8'h00;
    10'd700:data<=8'h11;
    10'd701:data<=8'h00;
    10'd702:data<=8'h00;
    10'd703:data<=8'h01;
    10'd704:data<=8'h00;
    10'd705:data<=8'hEF;
    10'd706:data<=8'h1D;
    10'd707:data<=8'h00;
    10'd708:data<=8'h00;
    10'd709:data<=8'h04;
    10'd710:data<=8'h00;
    10'd711:data<=8'h00;
    10'd712:data<=8'h00;
    10'd713:data<=8'h00;
    10'd714:data<=8'h0C;
    10'd715:data<=8'h01;
    10'd716:data<=8'h01;
    10'd717:data<=8'h00;
    10'd718:data<=8'h00;
    10'd719:data<=8'h00;
    10'd720:data<=8'h00;
    10'd721:data<=8'h00;
    10'd722:data<=8'h00;
    10'd723:data<=8'h00;
    10'd724:data<=8'h00;
    10'd725:data<=8'h00;
    10'd726:data<=8'h00;
    10'd727:data<=8'h00;
    10'd728:data<=8'h00;
    10'd729:data<=8'h00;
    10'd730:data<=8'h00;
    10'd731:data<=8'h00;
    10'd732:data<=8'h00;
    10'd733:data<=8'h00;
    10'd734:data<=8'h00;
    10'd735:data<=8'h00;
    10'd736:data<=8'h00;
    10'd737:data<=8'h00;
    10'd738:data<=8'h00;
    10'd739:data<=8'h00;
    10'd740:data<=8'h00;
    10'd741:data<=8'h00;
    10'd742:data<=8'h00;
    10'd743:data<=8'h00;
    10'd744:data<=8'h00;
    10'd745:data<=8'h00;
    10'd746:data<=8'h00;
    10'd747:data<=8'h00;
    10'd748:data<=8'h00;
    10'd749:data<=8'h00;
    10'd750:data<=8'h00;
    10'd751:data<=8'h00;
    10'd752:data<=8'h00;
    10'd753:data<=8'h00;
    10'd754:data<=8'h00;
    10'd755:data<=8'h00;
    10'd756:data<=8'h00;
    10'd757:data<=8'h00;
    10'd758:data<=8'h00;
    10'd759:data<=8'h00;
    10'd760:data<=8'h00;
    10'd761:data<=8'h00;
    10'd762:data<=8'h00;
    10'd763:data<=8'h00;
    10'd764:data<=8'h00;
    10'd765:data<=8'h00;
    10'd766:data<=8'h00;
    10'd767:data<=8'h00;
    10'd768:data<=8'h00;
    10'd769:data<=8'h00;
    10'd770:data<=8'h00;
    10'd771:data<=8'h00;
    10'd772:data<=8'h00;
    10'd773:data<=8'h00;
    10'd774:data<=8'h00;
    10'd775:data<=8'h00;
    10'd776:data<=8'h00;
    10'd777:data<=8'h00;
    10'd778:data<=8'h00;
    10'd779:data<=8'h00;
    10'd780:data<=8'h00;
    10'd781:data<=8'h00;
    10'd782:data<=8'h00;
    10'd783:data<=8'h00;
    10'd784:data<=8'h00;
    10'd785:data<=8'h00;
    10'd786:data<=8'h00;
    10'd787:data<=8'h00;
    10'd788:data<=8'h00;
    10'd789:data<=8'h00;
    10'd790:data<=8'h00;
    10'd791:data<=8'h00;
    10'd792:data<=8'h00;
    10'd793:data<=8'h00;
    10'd794:data<=8'h00;
    10'd795:data<=8'h00;
    10'd796:data<=8'h00;
    10'd797:data<=8'h00;
    10'd798:data<=8'h00;
    10'd799:data<=8'h00;
    10'd800:data<=8'h00;
    10'd801:data<=8'h00;
    10'd802:data<=8'h00;
    10'd803:data<=8'h00;
    10'd804:data<=8'h00;
    10'd805:data<=8'h00;
    10'd806:data<=8'h00;
    10'd807:data<=8'h00;
    10'd808:data<=8'h00;
    10'd809:data<=8'h00;
    10'd810:data<=8'h00;
    10'd811:data<=8'h00;
    10'd812:data<=8'h00;
    10'd813:data<=8'h00;
    10'd814:data<=8'h00;
    10'd815:data<=8'h00;
    default:data<=8'h00;
  endcase
endmodule

// Stage C: the approved night package is the first complete load contract.
// No image-bank writes, animation display or WAV start are performed here.
// All writes are a padded multiple of 256 words; the inherited write bridge
// cannot retire a short final burst. Cancellation drains the same descriptor
// with zeros before releasing ownership. Serial CRC assumes >=8 clocks/byte
// (physical SPI provides >=16); a faster malformed source is rejected.
module night_package_loader(
  input wire clk,rst,sd_ready,can_start,
  input wire command_toggle,cancel_toggle,
  input wire [1:0] target_theme,input wire target_valid,in_menu,
  // 85-a1: 自动预装载(电平=夜景静态图提交, 上升沿起一次装载; 下落在飞=取消)
  input wire auto_arm,
  // 85-a1: 主题过渡/菜单过渡电平(display_busy)——在飞取消, 防 anim_busy 优先级饿死 BMP 写桥
  input wire transition_busy,
  output reg [4:0] tbl_addr,output wire tbl_read,input wire [4:0] tbl_count,
  input wire tbl_valid,input wire [127:0] tbl_row,input wire [2:0] tbl_theme,
  output reg fs_start,output wire [31:0] fs_cluster,fs_size,
  output wire fs_abort,input wire fs_busy,fs_valid,fs_done,
  input wire [7:0] fs_byte,fs_error,
  output wire bridge_req,bridge_we,output wire [31:0] bridge_data,
  input wire bridge_ack,bridge_done_toggle,fifo_full,
  output wire busy,output reg cache_valid,
  output reg [1:0] cache_theme,   // 86-a1: 缓存归属主题(与 cache_valid 成对提交)
  output wire [19:0] write_words, // 86-a1: 补齐后写桥长度(按包合同, 顶层 write_len 消费)
  // 86-a1-02: 写桥所有权窗口——仅覆盖真实桥事务(WRITE_REQ 受理起至 WAIT_DONE
  // 退役止), 与整个 FSM 的 busy(WAIT_BUS 起即置)区分; 顶层写 mux 按本口选择,
  // 装载器"等待启动许可"期间不得屏蔽 BMP 写通道(外审三轮: 开机预载抢占)。
  output reg bridge_owner,
  output wire [3:0] report_state,output reg [7:0] error,
  output reg [19:0] words_written
);
  // 86-a1 双合同(两套已确认包; 外审"不做通用播放器"口径):
  //   文件字数与 256 字突发补齐分列; CRC 只核文件有效数据(填充字节在 PAD
  //   产生不经 CRC, 天然满足); 桥长=补齐后长度; 越界由 burst_words 封顶。
  localparam [31:0] T0_BYTES=32'd2191360, T2_BYTES=32'd1967648;
  localparam [19:0] T0_FILE=20'd547840,   T1_FILE=20'd471168,   T2_FILE=20'd491912;
  // 86-a1-04 勘误: THUMBNAIL=1 写桥(frame_read_write 覆写 BURST_SIZE=256,
  // 非 frame_fifo_write 缺省 128)按 256 字突发推进, wr_burst_finish=
  // (burst_cnt>=256) 而 App_wr_en 门控 (burst_cnt+write_cnt+we<latch) 使尾
  // 突发只推余数个字 → 余数∈[1,255] 时 burst_cnt 永到不了 256 → S_WRITE_BURST
  // 死锁, finish 永不出现 (tb_bridge_len_boundary: mod=208 实证卡死, 数据
  // 全落但无完成)。512,768=256*2002 本就整除、原本安全, a1_03 的"128 不整除"
  // 口误与"512 对齐"提法均有误; 保留 513,024(=256*2004, 板验 a1_03 所配)。
  localparam [19:0] T0_BURST=20'd547840,  T2_BURST=20'd492032;
  localparam [31:0] T0_CRC=32'h733C84E9,  T1_CRC=32'h63BDFC2B,  T2_CRC=32'h17950088;
  localparam [31:0] T1_BYTES=32'd2338304;
  localparam [19:0] T1_BURST=20'd584704;   // 471168 file words, pad 128 (256-divisible)
  // 88-A1: T1 rain contract joins (471,168/471,296 words, CRC 7854CB7F)
  wire is_t0 = target_theme==2'd0;
  wire is_t1 = target_theme==2'd1;
  wire [31:0] package_bytes = is_t0 ? T0_BYTES : is_t1 ? T1_BYTES : T2_BYTES;
  wire [19:0] burst_words   = is_t0 ? T0_BURST : is_t1 ? T1_BURST : T2_BURST;
  wire [31:0] payload_crc   = is_t0 ? T0_CRC   : is_t1 ? T1_CRC   : T2_CRC;
  // 86-a1: 事务合同锁存(外审规则3)——受理拍冻结 {主题,长度,补齐,CRC},
  // 在飞事务(PAD 终点/FIND 匹配/参考头 ROM 段/CRC 比对)只看锁存值,
  // 不受 target_theme 电平变化影响; cache_theme 提交也用锁存主题。
  reg [1:0]  t_theme;
  reg [31:0] t_bytes;
  reg [19:0] t_burst;
  reg [31:0] t_crc;
  wire is_t0l = t_theme==2'd0;   // latched view
  wire is_t1l = t_theme==2'd1;
  wire [31:0] txn_bytes = is_t0l ? T0_BYTES : is_t1l ? T1_BYTES : T2_BYTES;
  wire [19:0] txn_burst = is_t0l ? T0_BURST : is_t1l ? T1_BURST : T2_BURST;
  wire [31:0] txn_crc   = is_t0l ? T0_CRC   : is_t1l ? T1_CRC   : T2_CRC;
  assign write_words = txn_burst;
  localparam [3:0] IDLE=0,WAIT_BUS=1,FIND=2,PROBE_START=3,PROBE=4,
      PROBE_TAIL=5,WRITE_REQ=6,RELEASE=7,COPY_START=8,COPY=9,
      PAD=10,WAIT_DONE=11,FINISH=12;
  reg [3:0] state;
  reg req1,req2,accepted,can1,can2,cancel_seen;
  // 85-a1: 自动预装载状态(arm_d 边沿检测 / arm_latched 起载锁存 / fail_block 失败不自旋)
  reg arm_d,arm_latched,fail_block;
  reg in_menu_d;   // 86-a1: 菜单缓存重置边界边沿检测
  reg cmd_latch;
  reg [31:0] cluster;
  reg [21:0] bytes_seen;
  reg [23:0] shift;
  reg [1:0] byte_phase;
  reg cancelled,failed,write_issued,done_start;
  // bridge_owner 见端口注释; 由 write_issued 同窗驱动
  // 86-a1-04: 写完成合同收口(外审五轮)——bridge_done_toggle 是 mem 域每事务
  // 一翻的异步 toggle(top.v 源域翻转), 此处必须 2FF 同步进本域再用; 完成
  // 放行只认同步到的翻转沿, 不再认固定延时。wd_dwell 改为停滞看门狗:
  // PAD 满不再推进 / WAIT_DONE 完成翻转不到达 超过 WD_TIMEOUT 判 E98 并
  // 退役桥所有权(失败路径不发布缓存, 防静默悬挂持锁)。
  localparam [19:0] WD_TIMEOUT=20'd500000;   // 10ms @50MHz; 正常放行 <<1ms
  reg [19:0] wd_dwell;
  reg bd_s1,bd_s2;
  reg [31:0] crc;
  reg [7:0] crc_data;
  reg [3:0] crc_bits;
  reg pipeline_valid,pipeline_header;
  reg [7:0] pipeline_byte;
  reg [2:0] pad_gap;
  wire [7:0] expected_header;
  wire [7:0] rom_q;              // 88-A1: raw ROM word (ROM-internal reg); zero ranges gated below
  reg  hdr_zero_q;                // 88-A1: zero flag delayed one cycle to match ROM/pipeline latency

  wire [31:0] crc_step=(crc[0]^crc_data[0]) ?
      ({1'b0,crc[31:1]}^32'hedb88320) : {1'b0,crc[31:1]};
  wire pulse=req2!=accepted;
  wire cancel_event=can2!=cancel_seen;
  wire arm_rise=auto_arm && !arm_d;
  wire arm_fall=!auto_arm && arm_d;
  wire copy_word=state==COPY && fs_valid && bytes_seen<txn_bytes &&
                 byte_phase==3 && !cancelled && !failed;
  assign busy=state!=IDLE;
  assign tbl_read=state==FIND;
  assign fs_cluster=cluster;
  assign fs_size=txn_bytes;
  assign fs_abort=state==PROBE_TAIL || ((cancelled || failed) && fs_busy);
  assign bridge_req=state==WRITE_REQ;
  assign bridge_we=(copy_word && !fifo_full) ||
      (state==PAD && pad_gap==0 && words_written<txn_burst && !fifo_full);
  assign bridge_data=state==PAD ? 32'd0 : {fs_byte,shift};
  assign report_state=state==IDLE ? (error!=0 ? 4'he : cache_valid ? 4'd7 : 4'd0) :
      state==COPY ? 4'd5 : (cancelled || failed) ? 4'd6 : 4'd1;
  // 88-A1 compact index: real bytes live in [0,80) and [128,384); the probe
  // compares the zero ranges ([80,128), [384,512)) against a constant, so the
  // ROM stores only 336 bytes per page and fits one BRAM9K again.
  wire [8:0] hdr_desc_end=9'd384;
  wire hdr_real2=bytes_seen>=9'd128 && bytes_seen<hdr_desc_end;
  wire hdr_zero=(bytes_seen>=9'd80 && bytes_seen<9'd128) || bytes_seen>=hdr_desc_end || (hdr_real2 && bytes_seen[5:0]>=6'd48);
  wire [2:0] hdr_desc_idx=bytes_seen[8:6]-3'd2;
  wire [8:0] hdr_cidx=hdr_real2 ? 9'd80+{1'b0,hdr_desc_idx,5'd0}+{2'd0,hdr_desc_idx,4'd0}+{3'd0,bytes_seen[5:0]} : bytes_seen[8:0];
  wire [9:0] rom_addr=(t_theme==2'd0 ? 10'd0 : t_theme==2'd1 ? 10'd272 : 10'd544)+{1'b0,hdr_cidx};
  night_contract_rom reference(.clk(clk),
    .addr(rom_addr),.data(rom_q));
  always @(posedge clk) hdr_zero_q <= hdr_zero;
  assign expected_header = hdr_zero_q ? 8'd0 : rom_q;
  always @(posedge clk or posedge rst)begin
    if(rst)begin req1<=0;req2<=0;can1<=0;can2<=0;end
    else begin req1<=command_toggle;req2<=req1;can1<=cancel_toggle;can2<=can1;end
  end
  always @(posedge clk or posedge rst)begin
    if(rst)begin bd_s1<=0;bd_s2<=0;end
    else begin bd_s1<=bridge_done_toggle;bd_s2<=bd_s1;end
  end
  always @(posedge clk or posedge rst)begin
    if(rst)begin
      state<=IDLE;accepted<=0;cancel_seen<=0;tbl_addr<=0;fs_start<=0;cluster<=0;
      bytes_seen<=0;shift<=0;byte_phase<=0;words_written<=0;cache_valid<=0;cache_theme<=2'd3;error<=0;
      cancelled<=0;failed<=0;write_issued<=0;done_start<=0;bridge_owner<=0;wd_dwell<=0;
      crc<=32'hffffffff;crc_data<=0;crc_bits<=0;
      pipeline_valid<=0;pipeline_header<=0;pipeline_byte<=0;
      pad_gap<=0;
      arm_d<=0;arm_latched<=0;fail_block<=0;cmd_latch<=0;in_menu_d<=0;
      t_theme<=2'd3;t_bytes<=T2_BYTES;t_burst<=T2_BURST;t_crc<=T2_CRC;
    end else begin
      cancel_seen<=can2;
      pipeline_valid<=(state==PROBE || state==COPY) && fs_valid;
      pipeline_header<=bytes_seen<512;
      pipeline_byte<=fs_byte;
      if(fs_start && fs_busy)fs_start<=0;
      if(bridge_we)words_written<=words_written+1'b1;
      if(state!=PAD)pad_gap<=0;
      else if(bridge_we)pad_gap<=3'd7;
      else if(pad_gap!=0)pad_gap<=pad_gap-1'b1;
      if(crc_bits!=0)begin
        crc<=crc_step;crc_data<={1'b0,crc_data[7:1]};crc_bits<=crc_bits-1'b1;
      end
      if(state==COPY && fs_valid && bytes_seen>=512)begin
        if(crc_bits>1)begin failed<=1;error<=8'h96;end   // CRC 串行引擎欠账(流快于 8 拍/字节)
        else begin crc_data<=fs_byte;crc_bits<=8;end
      end
      // 85-a1 合同: 手动 pulse(数字4重试)不再是在飞取消——装载中按 4 由场景层锁存,
      // 此处只记命令意图(忙期收到=装载器空闲后自动受理, 不吞命令)。取消只有:
      // cancel_toggle(#/菜单)、transition_busy(主题/菜单过渡)、auto_arm 下落(切主题/
      // 回菜单)、sd_ready 掉(0x95)。已发桥的事务必须完整退役(PAD 补满后退桥)。
      if(pulse)begin
        accepted<=req2;cmd_latch<=1;fail_block<=0;
      end
      if(cancel_event && state!=IDLE)cancelled<=1;
      if(transition_busy && state!=IDLE && state!=FINISH)cancelled<=1;
      if(arm_fall && state!=IDLE && state!=FINISH)cancelled<=1;
      arm_d<=auto_arm;
      if(arm_rise)arm_latched<=1;
      if(!auto_arm)begin arm_latched<=0;fail_block<=0;end
      if(!sd_ready)cache_valid<=0;
      // 86-a1: 菜单=缓存重置边界(外审规则1)——in_menu 上升沿清有效标志;
      // 在飞走既有取消路径(arm 下落/transition), SDRAM 不清零只标无效。
      in_menu_d<=in_menu;
      if(in_menu && !in_menu_d)cache_valid<=0;
      if(!sd_ready && state!=IDLE)begin failed<=1;error<=8'h95;end
      case(state)
        IDLE:if(pulse || cmd_latch)begin
          // 手动路径(数字4重试): 清失败锁存, 其余同 82/83 合同; 锁事务合同
          cmd_latch<=0;fail_block<=0;arm_latched<=0;
          t_theme<=target_theme;
          error<=0;cancelled<=0;failed<=0;write_issued<=0;
          if(!target_valid || (target_theme!=2'd0 && target_theme!=2'd1 && target_theme!=2'd2) || in_menu)begin error<=8'h94;cache_valid<=0;end
          else if(cache_valid)state<=FINISH;
          else begin words_written<=0;state<=WAIT_BUS;end
        end else if(arm_latched && target_valid &&
                    (target_theme==2'd0 || target_theme==2'd1 || target_theme==2'd2) && !in_menu
                    && !cache_valid && !fail_block && sd_ready)begin
          // 85-a1 自动预装载: 夜景静态图提交(arm 上升沿锁存)后起一次后台装载;
          // arm 高电平不重复触发, cache 命中不重读, 失败后 fail_block 不自旋
          // (离开夜景重入或数字4手动重试才再试)。
          arm_latched<=0;error<=0;cancelled<=0;failed<=0;write_issued<=0;
          words_written<=0;state<=WAIT_BUS;
          t_theme<=target_theme;   // auto path accept
        end
        WAIT_BUS:if(cancelled || failed)state<=FINISH;
          else if(can_start)begin tbl_addr<=0;state<=FIND;end
        FIND:if(cancelled || failed)state<=FINISH;
          else if(tbl_addr>=tbl_count)begin failed<=1;error<=8'h91;state<=FINISH;end
          else if(tbl_valid)begin
            if(tbl_row[55:32]==24'h42494e && tbl_theme[1:0]==t_theme)begin
              if(tbl_row[127:96]!=txn_bytes || tbl_row[95:64]<2)begin
                failed<=1;error<=8'h92;state<=FINISH;
              end else begin cluster<=tbl_row[95:64];state<=PROBE_START;end
            end else tbl_addr<=tbl_addr+1'b1;
          end
        PROBE_START:if(cancelled || failed)state<=FINISH;
          else if(can_start && !fs_busy)begin
            bytes_seen<=0;fs_start<=1;state<=PROBE;
          end
        PROBE:begin
          if(fs_valid)bytes_seen<=bytes_seen+1'b1;
          if(pipeline_valid && pipeline_header && pipeline_byte!=expected_header)begin
            failed<=1;error<=8'h92;state<=PROBE_TAIL;
          end else if(cancelled || failed)begin fs_start<=0;state<=PROBE_TAIL;end
          else if(fs_done)begin failed<=1;error<=8'h95;state<=PROBE_TAIL;end
          else if(bytes_seen>=512 && !pipeline_valid)state<=PROBE_TAIL;
        end
        PROBE_TAIL:if(!fs_busy && (can_start || cancelled || failed))begin
          if(cancelled || failed)state<=FINISH;
          else begin done_start<=bd_s2;write_issued<=1;
            bridge_owner<=1;state<=WRITE_REQ;end
        end
        WRITE_REQ:if(bridge_ack)state<=RELEASE;
        RELEASE:if(!bridge_ack)begin
          if(cancelled || failed)state<=PAD;else state<=COPY_START;
        end
        COPY_START:if(cancelled || failed)state<=PAD;
          else if(!fs_busy && can_start)begin
            bytes_seen<=0;byte_phase<=0;shift<=0;crc<=32'hffffffff;crc_bits<=0;
            fs_start<=1;state<=COPY;
          end
        COPY:begin
          if(fs_valid)begin
            bytes_seen<=bytes_seen+1'b1;
            shift<={fs_byte,shift[23:8]};byte_phase<=byte_phase+1'b1;
            if(bytes_seen>=txn_bytes)begin failed<=1;error<=8'h95;end
            if(copy_word && fifo_full)begin failed<=1;error<=8'h97;end   // 86-a1-03: FIFO 满溢出(原混用 96, 外审要求分因)
          end
          if(pipeline_valid && pipeline_header && pipeline_byte!=expected_header)begin
            failed<=1;error<=8'h92;state<=PAD;
          end else if(cancelled || failed)begin fs_start<=0;state<=PAD;end
          else if(fs_done)begin
            if(fs_error!=0 || bytes_seen!=txn_bytes || byte_phase!=0)begin
              failed<=1;error<=8'h95;
            end
            state<=PAD;
          end
        end
        PAD:if(words_written==txn_burst)begin wd_dwell<=0;state<=WAIT_DONE;end
          else if(fifo_full)begin
            if(wd_dwell==WD_TIMEOUT)begin
              failed<=1;if(error==8'd0)error<=8'h98;   // 桥停摆,E97 时保留根因码
              bridge_owner<=0;state<=FINISH;
            end else wd_dwell<=wd_dwell+1'b1;
          end else wd_dwell<=0;
        WAIT_DONE:if(bd_s2!=done_start && !fs_busy && crc_bits==0)begin
          if(!failed && !cancelled && crc!=~txn_crc)begin failed<=1;error<=8'h93;end
          bridge_owner<=0;   // write transaction fully retired here
          state<=FINISH;
        end else if(wd_dwell==WD_TIMEOUT)begin
          // 86-a1-04: 完成翻转超时=写通道停滞(尾突发未释放/SDRAM 侧悬挂)。
          // 只报告并退役, 不放行发布(延时放行可能在数据落 SDRAM 前提交缓存)。
          failed<=1;if(error==8'd0)error<=8'h98;
          bridge_owner<=0;state<=FINISH;
        end else wd_dwell<=wd_dwell+1'b1;
        FINISH:begin
          fs_start<=0;
          if(cancelled || cancel_event)begin error<=0;cache_valid<=0;end
          else if(failed || !sd_ready)begin cache_valid<=0;fail_block<=1;
            if(!sd_ready)error<=8'h95;end
          else begin cache_valid<=1;cache_theme<=t_theme;end
          state<=IDLE;
        end
        default:state<=IDLE;
      endcase
    end
  end
endmodule
