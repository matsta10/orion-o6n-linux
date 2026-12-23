#!/bin/bash
# vaenc.sh <ffmpeg> <WxH> <h264|hevc> <tag> [extra enc opts]
# Encoder-only: 120 raw NV12 frames uploaded to VA surfaces, 3 attempts.
# Every attempt keeps its own output/log; an attempt is valid only if rc=0 and it decodes to 120 frames
# at the input size. Best fps is chosen among valid attempts, and PSNR/bitrate come from that same attempt.
F=$1; S=$2; c=$3; T=$4; shift 4; X="$@"
D=/root/vpub; O=$D/out-va; mkdir -p $O
src=$D/1080.nv12; [ $S = 3840x2160 ] && src=$D/4k.nv12
N=120; W=${S%x*}; H=${S#*x}
best=-1; bi=0
for i in 1 2 3; do
  out=$O/$T.$i.$c; log=$O/$T.$i.log
  t0=$(date +%s.%N)
  timeout -k 5 90 $F -hide_banner -y -vaapi_device /dev/null -f rawvideo -pix_fmt nv12 -s $S -r 30 -i $src -frames $N \
    -vf format=nv12,hwupload -c:v ${c}_vaapi $X -f $c $out > $log 2>&1 </dev/null; rc=$?
  t1=$(date +%s.%N)
  fps=$(echo "scale=1; $N/($t1-$t0)" | bc)
  info=$(ffprobe -v error -f $c -framerate 30 -count_frames -select_streams v -show_entries stream=width,height,nb_read_frames -of csv=p=0 $out 2>/dev/null)
  ps=$(ffmpeg -hide_banner -f rawvideo -pix_fmt nv12 -s $S -r 30 -i $src -f $c -framerate 30 -i $out -frames $N -lavfi "[1:v][0:v]psnr" -f null - 2>&1 </dev/null | grep -oE "average:[0-9.inf]+")
  ok=0; [ $rc = 0 ] && [ "$info" = "$W,$H,$N" ] && ok=1
  echo "ATTEMPT $T $i rc=$rc valid=$ok fps=$fps frames=[$info] psnr_$ps kbps=$(( $(stat -c %s $out 2>/dev/null || echo 0) * 8 * 30 / N / 1000 ))"
  if [ $ok = 1 ] && [ $(echo "$fps > $best" | bc) = 1 ]; then best=$fps; bi=$i; fi
done
if [ $bi = 0 ]; then echo "RESULT $T $c $S INVALID (no valid attempt) $(grep -iE 'error|invalid|fail|not supported' $O/$T.3.log | head -2 | tr '\n' ' ')"; exit 1; fi
out=$O/$T.$bi.$c
ps=$(ffmpeg -hide_banner -f rawvideo -pix_fmt nv12 -s $S -r 30 -i $src -f $c -framerate 30 -i $out -frames $N -lavfi "[1:v][0:v]psnr" -f null - 2>&1 </dev/null | grep -oE "average:[0-9.inf]+")
types=$(ffprobe -v error -f $c -framerate 30 -show_frames -show_entries frame=pict_type -of csv=p=0 $out 2>/dev/null | sort | uniq -c | tr -s ' ' | tr '\n' ' ')
echo "RESULT $T $c $S attempt=$bi fps=$best psnr_$ps kbps=$(( $(stat -c %s $out) * 8 * 30 / N / 1000 )) types=[$types]"
