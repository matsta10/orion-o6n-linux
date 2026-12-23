#!/bin/bash
# xcode.sh <ffmpeg> <tag> [extra enc opts]: HW decode -> HW encode, best of 2, PSNR vs SW decode of the source
F=$1; T=$2; shift 2; X="$@"; D=/root/vpub; O=$D/out-x; mkdir -p $O
run() { # name in dec enc
  local best=0
  for i in 1 2; do
    t0=$(date +%s.%N)
    timeout 120 $F -hide_banner -y -c:v $3 -i $2 -c:v $4 -b:v 8M $X -f matroska $O/$T-$1.mkv > $O/$T-$1.log 2>&1; rc=$?
    t1=$(date +%s.%N)
    n=$(ffprobe -v error -count_frames -select_streams v -show_entries stream=nb_read_frames -of csv=p=0 $2)
    f=$(echo "scale=0; $n/($t1-$t0)" | bc); [ $f -gt $best ] && best=$f
  done
  ps=$(ffmpeg -hide_banner -i $O/$T-$1.mkv -i $2 -lavfi "[0:v][1:v]psnr" -f null - 2>&1 | grep -oE "average:[0-9.inf]+")
  echo "XCODE $T $1 rc=$rc fps=$best psnr_$ps $(grep -iE 'error|fail' $O/$T-$1.log | head -1)"
}
run h264-to-hevc-1080 $D/1080.h264.mkv h264_v4l2m2m hevc_v4l2m2m
run hevc-to-h264-1080 $D/1080.hevc.mkv hevc_v4l2m2m h264_v4l2m2m
run h264-to-hevc-4k $D/4k.h264.mkv h264_v4l2m2m hevc_v4l2m2m
run hevc-to-h264-4k $D/4k.hevc.mkv hevc_v4l2m2m h264_v4l2m2m
