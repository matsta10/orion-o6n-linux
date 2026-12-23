#!/bin/bash
# usage: vpubench.sh <tag>   (run in the container; inputs in /root/vpub)
T=$1; D=/root/vpub; O=$D/out-$T; mkdir -p $O
F=/usr/local/bin/cix-ffmpeg
fps() { grep -oE "fps=[ 0-9.]+" "$1" | tail -1 | tr -d ' '; }
enc() { # name size src codec
  local n=$1 s=$2 src=$3 c=$4
  t0=$(date +%s.%N)
  timeout 120 $F -hide_banner -y -f rawvideo -pix_fmt nv12 -s $s -r 30 -i $src -c:v $c -b:v 8M -f ${c%%_*} $O/$n.${c%%_*} >$O/$n.log 2>&1; rc=$?
  t1=$(date +%s.%N); nfr=$(stat -c %s $src); nfr=$((nfr / (${s%x*} * ${s#*x} * 3 / 2)))
  wall=$(echo "scale=1; $nfr / ($t1 - $t0)" | bc)
  ps=$($F -hide_banner -f rawvideo -pix_fmt nv12 -s $s -r 30 -i $src -i $O/$n.${c%%_*} -lavfi "[1:v]crop=${s%x*}:${s#*x}:0:0[a];[a][0:v]psnr" -f null - 2>&1 | grep -oE "average:[0-9.inf]+")
  dim=$(ffprobe -v error -select_streams v -show_entries stream=width,height -of csv=p=0 $O/$n.${c%%_*})
  echo "ENC $n rc=$rc wallfps=$wall $(fps $O/$n.log) dims=$dim psnr_$ps"
}
dec() { # name input codec
  local n=$1 in=$2 c=$3
  t0=$(date +%s.%N)
  timeout 120 $F -hide_banner -y -c:v $c -i $in -f null - >$O/$n.log 2>&1; rc=$?
  t1=$(date +%s.%N)
  wh=$(ffprobe -v error -select_streams v -show_entries stream=width,height -of csv=p=0:s=x $in)
  timeout 120 $F -hide_banner -c:v $c -i $in -vf crop=${wh%x*}:${wh#*x}:0:0 -pix_fmt nv12 -f framemd5 $O/$n.md5 >/dev/null 2>&1
  ref=$(ffmpeg -hide_banner -i $in -pix_fmt nv12 -f framemd5 - 2>/dev/null | grep -v '^#' | md5sum | cut -c1-8)
  got=$(grep -v '^#' $O/$n.md5 | md5sum | cut -c1-8)
  nf=$(grep -vc '^#' $O/$n.md5)
  echo "DEC $n rc=$rc wallfps=$(echo "scale=1; $nf / ($t1 - $t0)" | bc) $(fps $O/$n.log) frames=$nf match_sw=$([ $ref = $got ] && echo yes || echo no)"
}
for i in 1 2 3; do
enc h264_1080p 1920x1080 $D/1080.nv12 h264_v4l2m2m
enc hevc_1080p 1920x1080 $D/1080.nv12 hevc_v4l2m2m
enc h264_4k 3840x2160 $D/4k.nv12 h264_v4l2m2m
enc hevc_4k 3840x2160 $D/4k.nv12 hevc_v4l2m2m
done
dec dec_h264_1080p $D/1080.h264.mkv h264_v4l2m2m
dec dec_hevc_1080p $D/1080.hevc.mkv hevc_v4l2m2m
dec dec_h264_4k $D/4k.h264.mkv h264_v4l2m2m
dec dec_hevc_4k $D/4k.hevc.mkv hevc_v4l2m2m
dec dec_h264_854x480 $D/480.h264.mkv h264_v4l2m2m
dec dec_hevc10_1080p $D/1080.hevc10.mkv hevc_v4l2m2m
