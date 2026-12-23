#!/bin/bash
# widths.sh [ffmpeg] [codec]: HW decode at various widths vs SW
F=${1:-ffmpeg}; C=${2:-h264}; cd /root/vpub; mkdir -p wtest
for w in 640 848 854 864 896 1280 1366; do
  s=wtest/w$w.$C.mkv
  [ -f $s ] || ffmpeg -hide_banner -v error -y -f lavfi -i testsrc2=s=${w}x480:r=30 -frames 60 -c:v $([ $C = hevc ] && echo libx265 || echo libx264) -pix_fmt yuv420p $s 2>/dev/null
  r=$(ffmpeg -v error -i $s -pix_fmt nv12 -f framemd5 - | grep -v '^#' | md5sum | cut -c1-8)
  rm -f /tmp/w.md5; timeout 30 $F -y -v error -c:v ${C}_v4l2m2m -i $s -pix_fmt nv12 -f framemd5 /tmp/w.md5 </dev/null 2>/tmp/w.err; rc=$?
  g=$(grep -v '^#' /tmp/w.md5 | md5sum | cut -c1-8)
  echo "w=$w rc=$rc frames=$(grep -vc '^#' /tmp/w.md5) match=$([ $r = $g ] && echo yes || echo no) $(head -c 120 /tmp/w.err | tr '\n' ' ')"
done
