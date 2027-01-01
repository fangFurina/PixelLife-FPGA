"""Generate the compact 140 menu motion tables from the approved v6 preview."""
from pathlib import Path
import subprocess
import imageio_ffmpeg
import numpy as np
from PIL import Image

root = Path(__file__).resolve().parents[1]
preview, = root.glob("UI*/*_v6.mp4")
decoder = subprocess.Popen(
    [imageio_ffmpeg.get_ffmpeg_exe(), "-loglevel", "error", "-i", str(preview),
     "-f", "rawvideo", "-pix_fmt", "rgb24", "-"], stdout=subprocess.PIPE)
samples = []
for i in range(243):
    raw = decoder.stdout.read(800 * 600 * 3)
    assert len(raw) == 800 * 600 * 3
    pixels = np.frombuffer(raw, np.uint8).reshape(600, 800, 3)
    if i == 23:
        outgoing = pixels.astype(np.float32)
    if 26 <= i <= 78:
        samples.append(pixels.astype(np.float32))
assert decoder.wait() == 0
terminal = np.asarray(Image.open(preview.with_name(preview.stem + "_\u7ec8\u5e27.png")).convert("RGB"))
incoming = samples[-1]
delta = incoming - outgoing
energy = (delta * delta).sum(axis=2)

# Fit the half-coverage times of the original ink bloom. Use a 128-pixel
# triangular mesh and interpolate within cells at the HDMI pixel rate.
arrival = np.zeros((6, 8), dtype=int)
for j in range(6):
    for i in range(8):
        x, y = min(i * 128, 799), min(j * 128, 599)
        window = np.s_[max(0, y-14):y+15, max(0, x-14):x+15]
        contrast = energy[window]
        curve = np.array([((f[window]-outgoing[window]) * delta[window]).sum() /
                          max(1, contrast.sum()) for f in samples])
        curve = np.maximum.accumulate(curve)
        arrival[j, i] = round(np.interp(.5, curve, np.arange(len(curve))) * 1.25)
arrival[:, -1] = arrival[:, -2] + (arrival[:, -1] - arrival[:, -2]) * 2
arrival = np.clip(arrival, 1, 57)
cases = []
for row in range(5):
    for col in range(7):
        a,b,c,d = (int(n) for n in (arrival[row,col], arrival[row,col+1],
                                   arrival[row+1,col], arrival[row+1,col+1]))
        for half, (origin, dx, dy) in enumerate(((a,b-a,c-a),(b+c-d,d-c,d-b))):
            cases.append(f"        7'h{row*16+col*2+half:03x}: plane = "
                         f"{{8'd{origin % 256},8'd{dx % 256},8'd{dy % 256}}};")
motion = [
    "module menu_ink_field(input wire [10:0] x, y, input wire [6:0] frac_x,frac_y, output reg [23:0] plane);",
    "    wire [7:0] sum = {1'b0,frac_x} + {1'b0,frac_y};",
    "    always @* begin",
    "      case ({y[9:7],x[9:7],sum[7]})",
    *cases, "        default: plane = 24'h390000;",
    "      endcase", "    end", "endmodule",
]

# Three ridge samples per two display columns. A one-line height code
# plus a native-pixel coverage ramp replaces the old replicated 8x8 blocks.
xs = np.arange(320, 800, 2)
profiles = [
    (126, 78, [(466,17,45,38),(574,42,48,36),(640,24,33,44),(745,28,37,32)]),
    (143,100, [(490,23,44,22),(605,27,52,24),(683,31,27,42),(746,19,24,28)]),
    (161,116, [(430,19,29,47),(520,13,34,19),(632,29,41,30),(710,23,33,25),(779,24,23,33)]),
]
words = [0] * 512
for level, (height, offset, peaks) in enumerate(profiles):
    ridge = height + 1.4*np.sin(xs*.093+level) + .8*np.sin(xs*.22) + .4*np.sin(xs*.48)
    for pos, amplitude, left, right in peaks:
        ridge -= amplitude*np.exp(-((xs-pos)/np.where(xs<pos,left,right))**2)
    for index, code in enumerate(np.clip(np.rint(ridge-offset),0,63).astype(int)):
        words[index] |= int(code) << (level * 6)

# Reuse the decorative ROM for three cloud ridges and the small square seal.
approved, = (p.parent for p in root.glob("UI*/140*/cloud_mountains_preview.png"))
cloud = np.asarray(Image.open(approved / "cloud_mountains_preview.png").convert("RGB"))
seal = np.asarray(Image.open(approved / "cloud_mountains_brand_seal_preview.png").convert("RGB"))
for x in range(36, 228):
    ink = np.maximum(0, cloud[128:160,x,1].astype(int) - 27)
    peaks = sorted(range(32), key=lambda y: int(ink[y]), reverse=True)
    rows = []
    for y in peaks:
        if ink[y] >= 14 and all(abs(y-old)>1 for old in rows):
            rows.append(y)
        if len(rows)==3:
            break
    for lane, y in enumerate(rows):
        if lane==0 and ink[y]<135:
            lane=1 if ink[y]>=65 else 2
        while lane<3 and words[256+x-36] & (32 << (6*lane)):
            lane+=1
        if lane<3:
            words[256+x-36] |= (32+y) << (6*lane)
for y in range(15):
    for x in range(15):
        red,green,blue=map(int,seal[65+y,119+x])
        ink=3 if green>=110 else 2 if red>=125 else 1 if red>=50 else 0
        words[448+2*y+x//8] |= ink << (2*(x%8))
lanes = [w & 511 for w in words] + [w >> 9 for w in words]
bytes_ = [w & 255 for w in lanes]
parity = [w >> 8 for w in lanes]
rom = [
    "module menu_ink_art_rom(input wire clk,input wire [8:0] addr,output wire [17:0] word);",
    "    wire [8:0] lo, hi;",
    "    assign word = {hi,lo};",
    '    EG_PHY_BRAM #(.MODE("DP8K"),.DATA_WIDTH_A("9"),.DATA_WIDTH_B("9"),',
    '        .REGMODE_A("NOREG"),.REGMODE_B("NOREG"),.CSA0("1"),.CSA1("1"),.CSA2("1"),',
    '        .CSB0("1"),.CSB1("1"),.CSB2("1"),',
]
for row in range(32):
    data = bytes(bytes_[row*32:(row+1)*32][::-1])
    if any(data):
        rom.append(f"        .INIT_{row:02X}(256'h{data.hex().upper()}),")
for row in range(4):
    data = sum(bit << i for i, bit in enumerate(parity[row*256:(row+1)*256]))
    if data:
        rom.append(f"        .INITP_{row:02X}(256'h{data:064X}),")
rom.extend(['        .GSR("DISABLE")) image(',
            "        .clka(clk),.addra({1'b0,addr,3'b111}),.doa(lo),",
            "        .clkb(clk),.addrb({1'b1,addr,3'b111}),.dob(hi),",
            "        .dia(9'd0),.dib(9'd0),.csa(3'b111),.csb(3'b111),",
            "        .cea(1'b1),.ceb(1'b1),.ocea(1'b1),.oceb(1'b1),",
            "        .wea(1'b0),.web(1'b0),.rsta(1'b0),.rstb(1'b0));", "endmodule"])
source = root / "src/osd/font_rom_info.v"
marker = b"// BEGIN GENERATED MENU LANDSCAPE"
old = source.read_bytes()
prefix = old.split(marker,1)[0].rstrip()
source.write_bytes(prefix+b"\n\n"+marker+b"\n"+("\n".join(motion+[""]+rom)+"\n").encode("ascii"))


