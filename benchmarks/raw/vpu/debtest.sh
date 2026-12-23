#!/bin/bash
# Debian (mainline) ffmpeg v4l2m2m smoke test. usage: debtest.sh <tag>
D=/root/vpub; O=$D/out-$1; mkdir -p $O
for c in h264 hevc; do
  timeout 60 ffmpeg -hide_banner -y -f rawvideo -pix_fmt nv12 -s 1920x1080 -r 30 -i $D/1080.nv12 -frames 120 -c:v ${c}_v4l2m2m -b:v 8M -f $c $O/deb_$c.$c >$O/deb_enc_$c.log 2>&1
  echo "DEB ENC $c rc=$? $(grep -oE 'frame= *[0-9]+' $O/deb_enc_$c.log | tail -1) $(grep -iE 'error|fail' $O/deb_enc_$c.log | head -2 | tr '\n' ' ')"
  timeout 60 ffmpeg -hide_banner -y -c:v ${c}_v4l2m2m -i $D/1080.$c.mkv -pix_fmt nv12 -f framemd5 $O/deb_dec_$c.md5 >$O/deb_dec_$c.log 2>&1
  rc=$?
  ref=$(ffmpeg -hide_banner -i $D/1080.$c.mkv -pix_fmt nv12 -f framemd5 - 2>/dev/null | grep -v '^#' | md5sum | cut -c1-8)
  got=$(grep -v '^#' $O/deb_dec_$c.md5 2>/dev/null | md5sum | cut -c1-8)
  echo "DEB DEC $c rc=$rc frames=$(grep -vc '^#' $O/deb_dec_$c.md5 2>/dev/null) match_sw=$([ "$ref" = "$got" ] && echo yes || echo no) $(grep -iE 'error|fail' $O/deb_dec_$c.log | head -2 | tr '\n' ' ')"
done
