#!/bin/bash
# extras.sh <tag>: Debian enc PSNR, 1084 check, Debian 10-bit decode, format lists
D=/root/vpub; O=$D/out-$1; mkdir -p $O
for c in h264 hevc; do
  echo "DEB ENC $c psnr: $(ffmpeg -hide_banner -f rawvideo -pix_fmt nv12 -s 1920x1080 -r 30 -i $D/1080.nv12 -i $O/deb_$c.$c -frames 120 -lavfi "[1:v]crop=1920:1080:0:0[a];[a][0:v]psnr" -f null - 2>&1 | grep -oE "average:[0-9.inf]+") dims=$(ffprobe -v error -show_entries stream=width,height -of csv=p=0 $O/deb_$c.$c)"
done
echo "CIX DEC h264 frame size: $(/usr/local/bin/cix-ffmpeg -hide_banner -c:v h264_v4l2m2m -i $D/1080.h264.mkv -frames 1 -f rawvideo - 2>/dev/null | wc -c) bytes (1080=3110400 1084=3121920)"
/usr/local/bin/cix-ffmpeg -hide_banner -c:v h264_v4l2m2m -i $D/1080.h264.mkv -frames 1 -f null - 2>&1 | grep -E "Stream.*Video|Output" | grep -oE "[0-9]{3,4}x[0-9]{3,4}" | tr "\n" " "; echo
timeout 60 ffmpeg -hide_banner -y -c:v hevc_v4l2m2m -i $D/1080.hevc10.mkv -f framemd5 $O/deb_dec_hevc10.md5 >$O/deb_dec_hevc10.log 2>&1; rc=$?
pf=$(grep -oE "Stream #0:0.*" $O/deb_dec_hevc10.log | tail -1)
echo "DEB DEC hevc10 rc=$rc frames=$(grep -vc "^#" $O/deb_dec_hevc10.md5) out: $pf"
grep -iE "error|fail|invalid" $O/deb_dec_hevc10.log | head -3
for v in /dev/video0 /dev/video1; do echo "== $v"; v4l2-ctl -d $v --list-formats-out-mplane 2>&1 | grep -E "\[|Type"; v4l2-ctl -d $v --list-formats-mplane 2>&1 | grep -E "\[|Type"; done
