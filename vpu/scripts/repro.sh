#!/bin/bash
# repro.sh <ffmpeg> <n> [loglevel]: repeat 4K HEVC->H.264 HW transcode, keep failing logs
F=$1; N=$2; L=${3:-info}; D=/root/vpub; O=$D/out-r; mkdir -p $O; fails=0
for i in $(seq 1 $N); do
  timeout -k 5 60 $F -hide_banner -loglevel $L -y -c:v hevc_v4l2m2m -i $D/4k.hevc.mkv -c:v h264_v4l2m2m -b:v 8M -f h264 $O/r.h264 > $O/r.log 2>&1 </dev/null; rc=$?
  [ $rc -ne 0 ] && { fails=$((fails+1)); cp $O/r.log $O/fail-$i.log; echo "run $i rc=$rc: $(grep -E 'Assert|rror' $O/r.log | head -2 | tr '\n' ' ')"; }
done
echo "fails=$fails/$N"
