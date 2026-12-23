#!/bin/sh
# amvx-swap.sh <amvx.ko>: live-swap amvx. Only safe when the LOADED module has the rmmod guard.
set -e
new=$1; [ -f "$new" ] || { echo "no $new"; exit 1; }
cur=$(cat /sys/module/amvx/srcversion 2>/dev/null || echo none)
case $cur in
  4D6FE1A96C95F91ED8DF2C0) echo "REFUSING: loaded amvx is the unguarded stock module"; exit 1;;
esac
# guarded builds: 72CBEF.. (gonciarz+guard), 668F9E.. (stock+guard), others built from guarded trees
if fuser -s /dev/video0 /dev/video1 2>/dev/null; then echo "video devices busy"; exit 1; fi
rmmod amvx
insmod "$new"
sleep 1
for d in /sys/class/devfreq/*; do
  case $(cat $d/name 2>/dev/null; basename $d) in *CIXH5000*) continue;; esac
  [ -w $d/governor ] && echo performance > $d/governor && echo "$d -> performance"
done
echo "loaded $(cat /sys/module/amvx/srcversion)"
ls /dev/video0 /dev/video1
