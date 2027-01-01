"""Export the sampled native ModelSim menu frames, including matched ink comparisons."""
from pathlib import Path
import subprocess
from PIL import Image
import imageio_ffmpeg

root = Path(__file__).resolve().parents[1] / "run_td/menu140"
out = root / "rtl_ink_a1_03"
raw = out / "rtl_frames.rgb"
old = root / "rtl_v6_final/rtl_frames.rgb"
size = 800 * 600 * 3
step = 4
last_age = 116
expected = last_age // step + 1
if raw.stat().st_size != expected * size:
    raise ValueError("Capture must contain each expected frame through age 116")
ffmpeg = imageio_ffmpeg.get_ffmpeg_exe()
subprocess.run([ffmpeg, "-y", "-loglevel", "error", "-f", "rawvideo", "-pixel_format",
                "rgb24", "-video_size", "800x600", "-framerate", "15", "-i", str(raw),
                "-vf", "tpad=stop_mode=clone:stop_duration=0.65", "-an", "-c:v", "libx264",
                "-crf", "17", "-pix_fmt", "yuv420p", "-movflags", "+faststart",
                str(out / "rtl_menu_motion.mp4")], check=True)


def read_frame(file, frame_index):
    file.seek(frame_index * size)
    return Image.frombytes("RGB", (800, 600), file.read(size))


with old.open("rb") as before, raw.open("rb") as rendered:
    terminal = read_frame(rendered, last_age // step)
    terminal.save(out / "rtl_menu_terminal.png")
    comparison = Image.new("RGB", (1200, 600))
    for col, age in enumerate((12, 20, 28)):
        prior = read_frame(before, age)
        current = read_frame(rendered, age // step)
        for row, frame in enumerate((prior, current)):
            comparison.paste(frame.resize((400, 300), Image.Resampling.LANCZOS),
                             (col * 400, row * 300))
    comparison.save(out / "ink_edge_comparison.png")

