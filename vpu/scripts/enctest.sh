#!/bin/bash
# enctest.sh <ffmpeg> [pixfmt] [WxH] [extra opts...]: 120-frame encode, PSNR vs source
F=$1; P=${2:-nv12}; S=${3:-1920x1080}; shift 3; X="$@"
D=/root/vpub; O=$D/out-enc; mkdir -p $O
src=$D/1080.nv12; [ $S = 3840x2160 ] && src=$D/4k.nv12
for c in h264 hevc; do
  t0=$(date +%s.%N)
  timeout 60 $F -hide_banner -y -f rawvideo -pix_fmt nv12 -s $S -r 30 -i $src -frames 120 -pix_fmt $P -c:v ${c}_v4l2m2m -b:v 8M $X -f $c $O/$c.$c > $O/$c.log 2>&1; rc=$?
  t1=$(date +%s.%N)
  ps=$(ffmpeg -hide_banner -f rawvideo -pix_fmt nv12 -s $S -r 30 -i $src -i $O/$c.$c -frames 120 -lavfi "[1:v][0:v]psnr" -f null - 2>&1 | grep -oE "average:[0-9.inf]+")
  br=$(ffprobe -v error -show_entries format=bit_rate -of csv=p=0 -f $c -framerate 30 $O/$c.$c 2>/dev/null)
  echo "$c pix=$P $S rc=$rc fps=$(echo "scale=0; 120/($t1-$t0)" | bc) psnr_$ps size=$(stat -c %s $O/$c.$c) kbps=$(( $(stat -c %s $O/$c.$c) * 8 * 30 / 120 / 1000 )) $(grep -iE 'error|invalid|fail' $O/$c.log | head -2 | tr '\n' ' ')"
done
