from pathlib import Path
from PIL import Image

root=Path(__file__).resolve().parents[1]
im=Image.open(root/'UI布局定稿'/'140水墨开场取样.png').convert('L')
# The lettering is rendered independently. This strip contains only the landscape.
small=im.crop((0,264,800,520)).resize((100,32),Image.Resampling.LANCZOS)
data=[]
for y in range(32):
    row=[]
    for x in range(100):
        v=small.getpixel((x,y)); row.append(0 if v<21 else 1 if v<30 else 2 if v<44 else 3)
    for x in range(0,128,4):
        word=0
        for lane in range(4):word=(word<<2)|(row[x+lane] if x+lane<100 else 0)
        data.append(word)
assert len(data)==1024
lines=['module menu_ink_landscape_rom(input wire clk,input wire [9:0] addr,output wire [7:0] word);',
       '    wire [8:0] q;', '    assign word=q[7:0];',
       '    EG_PHY_BRAM #(.MODE("SP8K"),.DATA_WIDTH_A("9"),.DATA_WIDTH_B("9"),',
       '        .REGMODE_A("NOREG"),.REGMODE_B("NOREG"),.CSA0("1"),.CSA1("1"),.CSA2("1"),']
for row in range(32):
    codes=''.join(f'{b:02X}' for b in data[row*32:(row+1)*32][::-1])
    lines.append(f"        .INIT_{row:02X}(256'h{codes}),")
lines.extend(['        .GSR("DISABLE")) image(',
    "        .clka(clk),.addra({addr,3'b111}),.doa(q),.clkb(1'b0),.addrb(13'd0),.dob(),",
    "        .dia(9'd0),.dib(9'd0),.csa(3'b111),.csb(3'd0),.cea(1'b1),.ceb(1'b0),",
    "        .ocea(1'b1),.oceb(1'b0),.wea(1'b0),.web(1'b0),.rsta(1'b0),.rstb(1'b0));",'endmodule'])
p=root/'src/osd/font_rom_info.v'; raw=p.read_bytes(); e=b'\r\n' if b'\r\n' in raw else b'\n'
if b'module menu_ink_art_rom' in raw:
    raise SystemExit('The current project uses make_ink_motion.py; legacy ROM was not written.')
mark=b'// BEGIN GENERATED MENU LANDSCAPE'
base=raw.split(mark,1)[0].rstrip()
p.write_bytes(base+e+e+e.join([mark,*[s.encode() for s in lines]])+e)
