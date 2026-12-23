for v in /dev/video0 /dev/video1; do
 echo "== $v $(cat /sys/class/video4linux/${v#/dev/}/name 2>/dev/null)"
 echo OUT: $(v4l2-ctl -d $v --list-formats-out | grep -oE "'[A-Z0-9 ]{4}'.*" | tr '\n' ';')
 echo CAP: $(v4l2-ctl -d $v --list-formats | grep -oE "'[A-Z0-9 ]{4}'.*" | tr '\n' ';')
done
echo "-- dec CAP try NV12 1920x1080:"; v4l2-ctl -d /dev/video0 --try-fmt-video=width=1920,height=1080,pixelformat=NV12 2>&1 | grep -E "Width|Pixel Format|Number of planes|Plane|Bytes per Line|Size Image" | tr -s ' ' | tr '\n' ' '; echo
echo "-- enc OUT try NV12 1920x1080:"; v4l2-ctl -d /dev/video1 --try-fmt-video-out=width=1920,height=1080,pixelformat=NV12 2>&1 | grep -E "Width|Pixel Format|Number of planes|Plane|Bytes per Line|Size Image" | tr -s ' ' | tr '\n' ' '; echo
echo "-- dec CAP try P010:"; v4l2-ctl -d /dev/video0 --try-fmt-video=width=1920,height=1080,pixelformat=P010 2>&1 | grep -E "Pixel Format|Number of planes|Size Image" | tr -s ' ' | tr '\n' ' '; echo
echo "-- dec CAP get-fmt (default):"; v4l2-ctl -d /dev/video0 --get-fmt-video 2>&1 | grep -E "Width|Pixel Format|Number of planes" | tr -s ' ' | tr '\n' ' '; echo
