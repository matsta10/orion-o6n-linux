#!/bin/bash
# mkvtest.sh <ffmpeg> [extra]: encode to MKV
F=$1; shift; cd /root/vpub
for c in h264 hevc; do
  rm -f /tmp/t.mkv
  timeout -k 3 30 $F -v error -y -f rawvideo -pix_fmt nv12 -s 1920x1080 -r 30 -i 1080.nv12 -frames 60 -c:v ${c}_v4l2m2m -b:v 8M "$@" -f matroska /tmp/t.mkv </dev/null 2>/tmp/mkv.err; rc=$?
  echo "$c rc=$rc $(ffprobe -v error -count_frames -show_entries stream=codec_name,nb_read_frames -of csv=p=0 /tmp/t.mkv 2>&1 | head -1) $(head -1 /tmp/mkv.err | cut -c1-120)"
done
