#!/bin/bash
# vadec.sh <ffmpeg> <in> <tag>: VA-API decode -> nv12 framemd5 vs software decode -> nv12. Untimed correctness check.
F=$1; IN=$2; T=$3; O=/root/vpub/out-vadec; mkdir -p $O
pf=nv12; ffprobe -v error -select_streams v -show_entries stream=pix_fmt -of csv=p=0 $IN | grep -q 10 && pf=p010le
ffmpeg -hide_banner -v error -i $IN -pix_fmt $pf -f framemd5 $O/$T.sw.md5 </dev/null
timeout -k 5 120 $F -hide_banner -y -init_hw_device vaapi=va:/dev/null -hwaccel vaapi -hwaccel_device va -hwaccel_output_format vaapi \
  -i $IN -vf hwdownload,format=$pf -f framemd5 $O/$T.va.md5 > $O/$T.log 2>&1 </dev/null; rc=$?
n_sw=$(grep -vc '^#' $O/$T.sw.md5); n_va=$(grep -vc '^#' $O/$T.va.md5 2>/dev/null)
same=$(diff <(grep -v '^#' $O/$T.sw.md5 | awk -F, '{print $6}') <(grep -v '^#' $O/$T.va.md5 2>/dev/null | awk -F, '{print $6}') | grep -c '^>')
echo "VADEC $T rc=$rc pix=$pf frames sw=$n_sw va=$n_va mismatched_or_extra=$same $(grep -iE 'error|fail|not supported|invalid' $O/$T.log | sort -u | head -2 | tr '\n' ' ')"
