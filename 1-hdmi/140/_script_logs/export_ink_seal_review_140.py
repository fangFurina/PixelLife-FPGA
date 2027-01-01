"""Export the native OSD captures for the selected cards and the stamp landing."""
from pathlib import Path
import subprocess
from PIL import Image
import imageio_ffmpeg

root = Path(__file__).resolve().parents[1] / 'run_td/menu140'
out = root / 'ink_seal_final_motion'
size = 800*600*3
for focus in range(3):
    path = root / f'ink_seal_final_focus_{focus}' / 'rtl_frames.rgb'
    raw = path.read_bytes()
    if len(raw) != size:
        raise ValueError(f'Focus {focus}: expected one complete RGB frame')
    Image.frombytes('RGB', (800,600), raw).save(out/f'focus_{focus}.png')

ff = imageio_ffmpeg.get_ffmpeg_exe()
movie = out / 'rtl_cloud_mountains_seal.mp4'
command = [ff,'-y','-loglevel','error','-f','rawvideo','-pixel_format','rgb24',
           '-video_size','800x600','-framerate','60','-i','-','-an','-c:v','libx264',
           '-crf','17','-pix_fmt','yuv420p','-movflags','+faststart',str(movie)]
with (out/'rtl_frames.rgb').open('rb') as main, (root/'ink_seal_landing/rtl_frames.rgb').open('rb') as seal:
    assert Path(main.name).stat().st_size==31*size and Path(seal.name).stat().st_size==13*size
    encoder = subprocess.Popen(command, stdin=subprocess.PIPE)
    for age in range(184):
        if age<139:
            source,number=main,age//5
        else:
            source,number=seal,min(age,151)-139
        source.seek(number*size)
        pixels=source.read(size)
        assert len(pixels)==size
        encoder.stdin.write(pixels)
    encoder.stdin.close()
    assert encoder.wait()==0
