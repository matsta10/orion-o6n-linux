#!/bin/bash
# probe.sh <ffmpeg> <tag>: encode 300 frames and describe the stream
F=$1; T=$2; D=/root/vpub; O=$D/out-probe; mkdir -p $O
for c in h264 hevc; do
  timeout 60 $F -hide_banner -y -f rawvideo -pix_fmt nv12 -s 1920x1080 -r 30 -i $D/1080.nv12 -c:v ${c}_v4l2m2m -b:v 8M -f $c $O/$T.$c > $O/$T.$c.log 2>&1
  echo "== $T $c $(ffprobe -v error -select_streams v -show_entries stream=profile,level,has_b_frames,refs,pix_fmt,color_range,color_space,width,height,coded_height -of compact=p=0 -f $c -framerate 30 $O/$T.$c)"
  ffprobe -v error -f $c -framerate 30 -show_entries frame=pict_type,key_frame -of csv=p=0 $O/$T.$c | awk -F, '{t=t $2} END{n=split(t,a,""); k=""; for(i=1;i<=n;i++) if(a[i]=="I") k=k" "i-1; print "frames=" n " I at:" k; print "types: " substr(t,1,80)}'
  [ $c = h264 ] && ffmpeg -v error -f h264 -i $O/$T.$c -c copy -bsf:v trace_headers -f null - 2>&1 | grep -E "entropy_coding_mode_flag|transform_8x8_mode_flag|num_ref_frames |pic_order_cnt_type|level_idc|profile_idc" | sort | uniq -c | head -8
  [ $c = hevc ] && ffmpeg -v error -f hevc -i $O/$T.$c -c copy -bsf:v trace_headers -f null - 2>&1 | grep -E "sps_max_dec_pic_buffering|amp_enabled|sample_adaptive_offset_enabled|strong_intra|sps_temporal_mvp|general_level_idc|cu_qp_delta_enabled|num_ref_idx_l0_default" | sort | uniq -c | head -10
done
