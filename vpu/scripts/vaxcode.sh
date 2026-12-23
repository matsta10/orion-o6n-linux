#!/bin/bash
# vaxcode.sh <ffmpeg> <va|vacopy|v4l2> <in.mkv> <h264|hevc> <tag> [extra enc opts]
# Full HW transcode at the same size, 3 attempts. Per attempt: rc, wall fps, CPU seconds (user+sys) per frame,
# output frames/dimensions. Valid = rc 0 and frame count/size equal to the input. Best fps among valid attempts;
# PSNR (vs software decode of the input) and bitrate come from that attempt.
F=$1; M=$2; IN=$3; c=$4; T=$5; shift 5; X="$@"
O=/root/vpub/out-vax; mkdir -p $O
ref=$(ffprobe -v error -count_frames -select_streams v -show_entries stream=width,height,nb_read_frames -of csv=p=0 $IN)
N=${ref##*,}
if [ $M = va ]; then
  P="-hwaccel vaapi -hwaccel_device /dev/null -hwaccel_output_format vaapi -i $IN -c:v ${c}_vaapi"
elif [ $M = vacopy ]; then
  P="-init_hw_device vaapi=va:/dev/null -filter_hw_device va -hwaccel vaapi -hwaccel_device va -hwaccel_output_format vaapi -i $IN -vf hwdownload,format=nv12,hwupload -c:v ${c}_vaapi"
else
  d=$(ffprobe -v error -select_streams v -show_entries stream=codec_name -of csv=p=0 $IN)
  P="-c:v ${d}_v4l2m2m -i $IN -c:v ${c}_v4l2m2m"
fi
best=-1; bi=0; TIMEFORMAT='%R %U %S'
for i in 1 2 3; do
  out=$O/$T.$i.$c; log=$O/$T.$i.log
  tm=$( { time timeout -k 5 120 $F -hide_banner -y $P -b:v 8M $X -f $c $out > $log 2>&1 </dev/null; echo "rc=$?" >> $log; } 2>&1 )
  rc=$(grep -oE '^rc=[0-9]+' $log | tail -1 | cut -d= -f2)
  read r u s <<< "$tm"
  fps=$(echo "scale=1; $N/$r" | bc); cpf=$(echo "scale=2; ($u+$s)*1000/$N" | bc)
  info=$(ffprobe -v error -f $c -framerate 30 -count_frames -select_streams v -show_entries stream=width,height,nb_read_frames -of csv=p=0 $out 2>/dev/null)
  ok=0; [ "$rc" = 0 ] && [ "$info" = "$ref" ] && ok=1
  echo "ATTEMPT $T $i rc=$rc valid=$ok fps=$fps wall=${r}s cpu_ms_per_frame=$cpf user=$u sys=$s frames=[$info] ref=[$ref]"
  if [ $ok = 1 ] && [ $(echo "$fps > $best" | bc) = 1 ]; then best=$fps; bi=$i; fi
done
if [ $bi = 0 ]; then echo "RESULT $T INVALID $(grep -iE 'error|invalid|fail|not supported' $O/$T.3.log | head -2 | tr '\n' ' ')"; exit 1; fi
out=$O/$T.$bi.$c
# index-aligned: the mkv sources do not start at pts 0, so pair frames by number, not timestamp
ps=$(ffmpeg -hide_banner -f $c -i $out -i $IN -lavfi "[0:v]setpts=N/30/TB[a];[1:v]setpts=N/30/TB[b];[a][b]psnr" -f null - 2>&1 </dev/null | grep -oE "average:[0-9.inf]+")
br=$(( $(stat -c %s $out) * 8 * 30 / N / 1000 ))
echo "RESULT $T $M $c attempt=$bi fps=$best psnr_$ps kbps=$br"
