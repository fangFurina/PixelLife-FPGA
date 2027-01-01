"""Compare every captured 800x600 menu frame with the approved 48 fps preview."""
import csv
from pathlib import Path
import subprocess
from contextlib import ExitStack
import imageio_ffmpeg
import numpy as np
from PIL import Image

root = Path(__file__).resolve().parents[1] / "run_td/menu140"
reference, = root.parents[1].glob("UI*/*_v6.mp4")
report = root / "rtl_v6_final"
ffmpeg = imageio_ffmpeg.get_ffmpeg_exe()
width, height = 800, 600
size = width * height * 3
expected = 185
capture = report / "rtl_frames.rgb"
tail = root / "rtl_v6_tail" / "rtl_frames.rgb"
split_age = 142
if capture.stat().st_size < split_age * size or tail.stat().st_size != (expected - split_age) * size:
    raise ValueError("Expected all 185 uncompressed frames from ModelSim")


def decode():
    args = [ffmpeg, "-loglevel", "error", "-i", str(reference),
            "-f", "rawvideo", "-pix_fmt", "rgb24", "-"]
    return subprocess.Popen(args, stdout=subprocess.PIPE)


def encode(name, resolution):
    args = [ffmpeg, "-y", "-loglevel", "error", "-f", "rawvideo", "-pix_fmt",
            "rgb24", "-s", resolution, "-r", "60", "-i", "-", "-an", "-c:v",
            "libx264", "-crf", "17", "-pix_fmt", "yuv420p", "-movflags",
            "+faststart", str(report / name)]
    return subprocess.Popen(args, stdin=subprocess.PIPE)


decoder = decode()
side = encode("reference_left_rtl_right.mp4", "1600x600")
rtl = encode("rtl_capture.mp4", "800x600")
areas = {"overall": np.s_[:, :], "mountains": np.s_[76:203, 320:800],
         "flower": np.s_[117:149, 40:208], "cards": np.s_[206:444, 20:780]}
ref_index = -1
with ExitStack() as stack:
    before = stack.enter_context(capture.open("rb"))
    after = stack.enter_context(tail.open("rb"))
    file = stack.enter_context((report / "per_frame_error.csv").open("w", newline=""))
    rows = csv.writer(file)
    rows.writerow(["rtl_age", "v6_frame", *(f"{area}_mae_rgb" for area in areas),
                   "pixels_equal"])
    for age in range(expected):
        # Preview starts on static live UI. Frame 26 is the button press.
        target = 26 + round(age * 48 / 60)
        while ref_index < target:
            raw = decoder.stdout.read(size)
            assert len(raw) == size
            v6 = np.frombuffer(raw, np.uint8).reshape(height, width, 3)
            ref_index += 1
        raw = (before if age < split_age else after).read(size)
        rendered = np.frombuffer(raw, np.uint8).reshape(height, width, 3)
        delta = np.abs(rendered.astype(np.int16) - v6.astype(np.int16))
        rows.writerow([age, target, *(round(float(delta[box].mean()), 3) for box in areas.values()),
                       int((delta == 0).all(axis=2).sum())])
        paired = np.concatenate((v6, rendered), axis=1)
        side.stdin.write(paired.tobytes())
        rtl.stdin.write(raw)
        if age in (0, 18, 34, 48, 60, 80, 110, 151, 184):
            Image.fromarray(paired).save(report / f"comparison_{age:03}.png")
# Compare the fully settled layout as well as the synchronized animation.
v6_terminal = np.asarray(Image.open(reference.with_name(reference.stem + "_\u7ec8\u5e27.png")).convert("RGB"))
Image.fromarray(np.concatenate((v6_terminal, rendered), axis=1)).save(report / "comparison_terminal.png")
for hold_age in range(expected, 242):
    target = 26 + round(hold_age * 48 / 60)
    while ref_index < target:
        final = decoder.stdout.read(size)
        assert len(final) == size
        v6 = np.frombuffer(final, np.uint8).reshape(height, width, 3)
        ref_index += 1
    side.stdin.write(np.concatenate((v6, rendered), axis=1).tobytes())
    rtl.stdin.write(raw)
while decoder.stdout.read(size):
    pass
assert decoder.wait() == 0
for encoder in (side, rtl):
    encoder.stdin.close()
    assert encoder.wait() == 0
print(f"Compared {expected} frames at 800 x 600")

