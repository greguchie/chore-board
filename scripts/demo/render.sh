#!/bin/bash
# Turns two Simulator recordings (alex.mp4, sam.mp4, started together) into the
# side-by-side demo: demo.mp4 plus a looping demo.gif for the README.
# Run it in the folder holding the recordings, after `python3 canvas.py` (see docs/demo.md).
# The segment times below fit one particular take: adjust them for a new recording.
set -euo pipefail

# Simulator recordings only write a frame when the screen changes. Re-time both to a
# steady 30 fps first, so the same timestamp means the same moment in both videos.
for f in alex sam; do
  ffmpeg -nostdin -v error -y -i "$f.mp4" -vf fps=30 -c:v libx264 -crf 16 -preset fast "${f}30.mp4"
done

rm -f seg*.mp4 list.txt demo.mp4
n=0
# start end speed: one line per scene, matching canvas1.png, canvas2.png, ...
while read -r s e sp; do
  n=$((n+1))
  dur=$(python3 -c "print(($e-$s)/$sp)")
  ffmpeg -nostdin -v error -y -i alex30.mp4 -i sam30.mp4 -loop 1 -i "canvas$n.png" \
    -filter_complex "[0:v]trim=start=$s:end=$e,setpts=(PTS-STARTPTS)/$sp,scale=540:1174[a];[1:v]trim=start=$s:end=$e,setpts=(PTS-STARTPTS)/$sp,scale=540:1174[b];[2:v][a]overlay=30:110:shortest=1[c];[c][b]overlay=600:110,format=yuv420p" \
    -t "$dur" -r 30 -c:v libx264 -crf 22 -preset slow "seg$n.mp4"
  echo "file seg$n.mp4" >> list.txt
done <<'SEGS'
4.5 9.5 1
12.5 17.5 1
21.5 31.5 1.5
31.5 38.5 1
SEGS
ffmpeg -nostdin -v error -y -f concat -i list.txt -c copy -movflags +faststart demo.mp4

ffmpeg -nostdin -v error -y -i demo.mp4 \
  -vf "fps=12,scale=640:-1:flags=lanczos,split[a][b];[a]palettegen=max_colors=128:stats_mode=diff[p];[b][p]paletteuse=dither=bayer:bayer_scale=4:diff_mode=rectangle" \
  -loop 0 demo.gif
ls -la demo.mp4 demo.gif
