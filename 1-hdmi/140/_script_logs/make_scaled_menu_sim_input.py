from pathlib import Path
import numpy as np

root=Path(__file__).resolve().parents[1]/'run_td/menu140'
with (root/'menu_input.hex').open('rb') as source:
    original=np.fromiter((int(line,16) for line in source),dtype=np.uint32).reshape(600,800)
for focus in range(3):
    image=np.full((600,800),0x101318,dtype=np.uint32)
    left=15
    for tile in range(3):
        selected=tile==focus
        width,height,top=(278,202,196) if selected else (238,173,215)
        dx=np.arange(width-8)
        dy=np.arange(height)
        sx=np.minimum(239, dx-dx//8+dx//64 if selected else dx+dx//32+dx//64)
        sy=3*dy-dy//32 if selected else 3*dy+dy//2-dy//32
        source_lines=np.minimum(179,(sy*3+5)//10)
        image[top:top+height,left+4:left+width-4]=original[
            210+source_lines[:,None],24+tile*256+sx[None,:]]
        left+=width+8
    np.savetxt(root/f'preview_input_{focus}.hex',image.reshape(-1),fmt='%06x')
