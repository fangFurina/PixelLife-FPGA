from pathlib import Path
from PIL import Image,ImageDraw,ImageFont

root=Path(__file__).resolve().parents[1]
fonts=Path('C:/Windows/Fonts')
words=[]
def raster(width,height,labels,triangles=()):
    canvas=Image.new('L',(width,height)); draw=ImageDraw.Draw(canvas)
    for x,y,text,size,face in labels:
        font=ImageFont.truetype(str(fonts/face),size)
        l,t,r,b=draw.textbbox((0,0),text,font=font)
        assert 0<=x-(r-l)//2 and x+(r-l+1)//2<=width and b-t<=height
        draw.text((x-(r-l)//2-l,y-(b-t)//2-t),text,font=font,fill=255)
    for triangle in triangles: draw.polygon(triangle,fill=255)
    for row in range(height):
        for group in range(0,width,16):
            word=0
            for col in range(group,group+16):
                v=canvas.getpixel((col,row)); word=(word<<2)|(0 if v<32 else 1 if v<100 else 2 if v<184 else 3)
            words.append(word)

kai='simkai.ttf'; sans='msyh.ttc'
raster(128,32,[(64,16,'选择主题',32,kai)])
for name in ('晨光熹微','雨巷微澜','夜窗流光'):
    raster(96,23,[(48,11,name,23,kai)])
# Preview coordinates are relative to the 224,513 footer origin.
raster(352,18,[(60,9,'切换',18,sans),(149,9,'OK',17,'segoeuib.ttf'),
               (192,9,'进入',18,sans),(281,11,'*',17,'segoeuib.ttf'),
               (324,9,'返回',18,sans)],
       [((10,9),(18,4),(18,14)),((23,4),(31,9),(23,14))])
raster(64,14,[(32,7,'像素生息',14,kai)])
start=670
footer=words[start:start+396]
keep=(*range(5),*range(8,14),*range(17,22))
assert all(footer[row*22+c]==0 for row in range(18) for c in range(22) if c not in keep)
words[start:start+396]=[footer[row*22+c] for row in range(18) for c in keep]
assert len(words)==1014
lines=['module menu_coverage_rom(input wire clk,input wire [9:0] addr,output reg [31:0] bits);','always @(posedge clk) begin','    case (addr)']
lines.extend(f"        10'd{i}: bits<=32'h{word:08X};" for i,word in enumerate(words) if word)
lines.extend(["        default: bits<=32'd0;",'    endcase','end','endmodule'])
p=root/'src/osd/font_rom_info.v'; data=p.read_bytes(); eol=b'\r\n' if b'\r\n' in data else b'\n'; begin=b'// BEGIN GENERATED MENU COVERAGE ROM'; end=b'// END GENERATED MENU COVERAGE ROM'; head,tail=data.split(begin,1)
p.write_bytes(head+eol.join([begin,*[line.encode() for line in lines],end])+eol+tail.split(end,1)[1].lstrip(b'\r\n'))
