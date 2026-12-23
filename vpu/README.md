# Hardware video encode and decode (amvx)

The VPU needs CIX's out-of-tree `amvx` driver (GPL-2.0) and its firmware (`.fwb` files, closed).

The short version: build the driver from CIX's upstream `cix_mainline_dev` branch with gonciarz's patches plus the ones in `driver-patches/`, and use FFmpeg master with the patches in `ffmpeg-patches/`. That combination is faster than CIX's own FFmpeg build and correct in every test I ran. CIX's FFmpeg only works with the unpatched driver.

## Mainline FFmpeg vs CIX's FFmpeg

CT with `/dev/video0` and `/dev/video1` passed through, testsrc2 raw input, 8 Mb/s, wall-clock fps, best of 3, PSNR against the source. The host was moderately busy, so allow about 10% noise.

| | CIX FFmpeg 7.1.2, stock driver | Debian FFmpeg 7.1.5, patched driver | **FFmpeg master + patches, patched driver** |
|---|---|---|---|
| H.264 encode 1080p / 4K | 427 / 116 fps | 399 / 118 fps | **535 / 133 fps** |
| HEVC encode 1080p / 4K | 410 / 106 fps | 418 / 81 fps | **475 / 117 fps** |
| H.264 decode 1080p / 4K | 719 / 178 fps | 695 / 156 fps | **887 / 175 fps** |
| HEVC decode 1080p / 4K | 765 / 198 fps | 759 / 189 fps | **1037 / 225 fps** |
| HEVC 10-bit decode | P010, bit-exact | NV12, broken colour | P010, bit-exact |
| Transcode 4K HEVC to H.264 | 69 fps, output 3840x2164 (wrong) | 78 fps, aborts now and then | **87 fps**, correct size, no aborts in 30 runs |
| Encode quality, H.264 1080p | 45.5 dB | 44.8 dB | 44.8 dB |

All decodes are bit-exact against the software decoder unless noted. The quality gap is encoder defaults, not the driver: CIX's build uses a 120-frame GOP with B-frames, while mainline defaults to a GOP of 12 and has no B-frame support. With `-g 120` mainline matches CIX's build run without B-frames to within 0.01 dB, so B-frames are worth about 0.5 dB.

How to run it:

```
ffmpeg -c:v h264_v4l2m2m -i in.mp4 -c:v hevc_v4l2m2m -b:v 8M -g 120 -f mp4 out.mp4
```

- Always pass `-g`; the default GOP of 12 costs quality.
- MKV output fails with every build, CIX's included, because the v4l2m2m encoders give the muxer no codec header. Write MP4 or raw `.h264`/`.hevc` and remux with `-c copy`.
- 10-bit HEVC decode needs FFmpeg master with `ffmpeg-patches/0001` and `0002`.

### Driver patches (`driver-patches/`)

On top of `cix_mainline_dev` (51d1ec0), [gonciarz's series](https://github.com/gonciarz/gentoo-radxa-orion-o6n) (delete the `const unsigned int stride_align = 1;` line by hand for stride-64) and `amvx-rmmod-guard.patch`:

1. `0001`: keep the negotiated frame stride. gonciarz's stride-64 patch re-aligned the capture stride at allocation time, so any decode width that isn't a multiple of 64 (848, 854, 864, 1366) made the firmware write past its buffers ("MMU ABORT"). All 7 widths I tried are now bit-exact for H.264 and HEVC.
2. `0002`: don't shrink a full-frame decoder crop (854 was rounded down to 852).

### FFmpeg patches (`ffmpeg-patches/`)

Against FFmpeg master (2f9b44c128), made with `git format-patch`. Not submitted upstream yet.

1. `avcodec/v4l2_fmt: add P010`.
2. `avcodec/v4l2_context: prefer a raw format with the requested bit depth`, so 10-bit streams decode to P010 instead of NV12.
3. `avcodec/v4l2_context: reinit the capture queue when its layout changes`, which also fixes the odd-width failures with an unpatched driver.
4. `avcodec/v4l2_m2m_dec: queue a pending packet instead of returning EAGAIN`, which fixes "Assertion pkt failed" aborts during hardware transcodes (4 in 15 runs before, none in 30 after).

### Still missing

- No B-frames, rate-control mode, constant QP or HEVC profile and level options in the mainline v4l2m2m encoder.
- The driver writes HEVC level 1 into every stream (CIX's FFmpeg too), and loses the end-of-stream signal when no output buffer is queued, so ffmpeg can hang after an encoder error.
- No zero-copy path in mainline FFmpeg for this decoder.
- 10-bit encode and the VP8, VP9, AV1, MPEG-2 and JPEG paths are untested.

The 1084-line height padding some people see comes from Chromium changes in the ncz-os copy of the driver, not from CIX's upstream source. A driver built from upstream decodes at 1080.

The test scripts are in `scripts/`. The rest of this page covers the stock driver and CIX's FFmpeg.

## Warning: never rmmod the stock module

On ACPI boots the VPU probes about 13 ms before `scmi-perf-domain` registers, so the driver logs `MVX dev: Failed to get perf domain, skip devfreq initialization` and runs without DVFS. On unload, `mvx_devfreq_remove()` then calls `dev_pm_domain_detach()` on a NULL pointer:

```
Internal error: Oops [#1] SMP  Comm: rmmod
pc : dev_pm_domain_detach+0x8/0x80
lr : mvx_devfreq_remove.isra.0+0xdc/0x150 [amvx]
 mvx_dev_remove -> mvx_pdev_remove -> mvx_dev_exit -> mvx_exit
```

My host runs with `kernel.panic_on_oops = 1` (check yours with `sysctl kernel.panic_on_oops`), so that oops rebooted the host on the spot and killed everything running in the containers. With the stock module, change it only by installing the new file and rebooting.

`amvx-rmmod-guard.patch` fixes the oops by checking the pointer first. It builds cleanly against 7.3.6 and applies to the current `cix_mainline_dev` branch. I've tested it on the board: `rmmod amvx` returns cleanly and `modprobe amvx` brings the driver back, both with DVFS uninitialised (the normal boot case) and with it running after a reload.

## Build

Source: [cixtech/cix_opensource__vpu_driver](https://github.com/cixtech/cix_opensource__vpu_driver), branch `cix_mainline_dev`. My copy came from the VPU source in the [ncz-os/cix-installer](https://gitlab.com/ncz-os/cix-installer) assets, which already carries the `strscpy` fix for 7.3.

```sh
cd cix-vpu       # the driver source
patch -p1 < /path/to/this/repo/vpu/amvx-rmmod-guard.patch    # recommended
make -C /usr/src/linux-headers-$(uname -r) M=$PWD modules
cp amvx.ko /lib/modules/$(uname -r)/updates/
cp firmware-binaries/*.fwb /lib/firmware/
echo amvx > /etc/modules-load.d/amvx.conf
depmod -a && reboot
```

Not DKMS: rebuild after every kernel change. After the reboot `/dev/video0` is the decoder (`mvxdec`) and `/dev/video1` the encoder (`mvxenc`).

## FFmpeg

| FFmpeg | Decode (`h264_v4l2m2m`, `hevc_v4l2m2m`) | Encode |
|---|---|---|
| CIX's build (7.1.2, `cix-ffmpeg` below) | works, bit-exact against software decode | works |
| Debian 13's ffmpeg 7.1 | works, bit-exact, outputs 1080 lines | runs, but the output is garbage (PSNR 9.3 dB) |

Debian's encoder fails on an NV12 plane layout mismatch (`MVX if: Buffer plane too small` in dmesg). gonciarz's single-buffer-formats patch (below) fixes it: with that patch Debian's hevc_v4l2m2m encode goes from PSNR 9.3 dB to 45.2 dB and the dmesg errors stop. The catch is that it breaks CIX's FFmpeg, see below.

CIX publishes it as `cix-ffmpeg` 7.1.2 plus `cix-libavcodec61`, `cix-libavformat61` and `cix-libavutil59` in the Debian 13 pool of its apt repo ([setup instructions](https://github.com/cixtech/cix-developer-docs/wiki/CIX-PPA-User-Manual-(Open%E2%80%90Source-Driver-Edition))). I used the repack from [ncz-os/cix-installer](https://gitlab.com/ncz-os/cix-installer) (`assets/cix-mm/bundle.tgz`, extracted by its `post-install/83-vpu-ffmpeg.sh`), which bundles the extra Debian libraries it needs. As far as I can tell CIX hasn't published the source for its 7.1.2 changes yet; its public patch repo only covers 5.1.7.

I keep it in `/opt/cix-ffmpeg` in the container with a small wrapper, so it doesn't clash with Debian's:

```sh
#!/bin/sh
# /usr/local/bin/cix-ffmpeg
exec env LD_LIBRARY_PATH=/opt/cix-ffmpeg/cixlib /opt/cix-ffmpeg/bin/ffmpeg "$@"
```

It needs Debian's ffmpeg libraries installed for its other dependencies. The encode I benchmarked:

```sh
cix-ffmpeg -f rawvideo -pix_fmt nv12 -s 1920x1080 -r 30 -i in.nv12 -c:v hevc_v4l2m2m -b:v 8M -f hevc out.hevc
```

The encoder pads the height to a multiple of 16, so 1080p is coded as 1084 lines and cropped back by the SPS. Encoded files play at 1920x1080. CIX's decoder, though, hands back the padded 1920x1084 frames, so crop when you decode with it.

## Speed

CT with `/dev/video0` and `/dev/video1` passed through, raw NV12 input from disk, 8 Mb/s, wall-clock fps, best of 3, re-run on a quiet host for the encode rows (the decode rows are from an earlier run with the host busy compiling, so they're on the low side):

| cix-ffmpeg | 1080p | 4K |
|---|---|---|
| H.264 encode | 421 fps (PSNR 45.5 dB) | 108 fps (38.0 dB) |
| HEVC encode | 390 fps (45.8 dB) | 101 fps (38.9 dB) |
| H.264 decode | 246 fps | 120 fps |
| HEVC decode | 298 fps | 163 fps |
| HEVC 10-bit decode | 255 fps | |

For comparison, a Rock 5 (RK3588) does about 504 and 137 fps for H.264 encode at 1080p and 4K. Full tables, the scripts and raw logs are in [../benchmarks/](../benchmarks/README.md#vpu-amvx).

DVFS never initialises at boot (the probe race above), but that costs nothing. After a live reload DVFS does come up (150 MHz to 1.2 GHz), and with the `performance` governor the encode speed matches the no-DVFS case within noise. `simple_ondemand` is worse: it idles at 150 MHz and cut 1080p H.264 encode from about 420 to 134 fps. So fixing the probe order would only save power.

## gonciarz's patches

gonciarz posted a set of amvx fixes on the [Radxa forum](https://forum.radxa.com/t/patches-for-cixs-vpu-driver/31938), filed upstream as cixtech issues #11 to #15. The patches are in [gonciarz/gentoo-radxa-orion-o6n](https://github.com/gonciarz/gentoo-radxa-orion-o6n/tree/main/media-video/cix-vpu-driver/files) (GPL-2.0). I've linked rather than copied them. All are decode-side fixes for browsers, GStreamer and zero-copy: try-fmt-size, single-buffer-formats, p010-default, stride-64, buffer-limit (8K 10-bit), vp8-4096 and poll-wakeup. None of them changes encode speed.

They apply to the ncz-os source with offsets, with two exceptions in stride-64:

- the dqbuf `vb->memory` hunk is already there, so skip it;
- the `mvx_buffer.c` hunk fails because that source has a local `const unsigned int stride_align = 1;`. Delete that line by hand so the new `stride_align` parameter takes effect.

That module (their patches plus the guard) builds against 7.3.6. I tested it on the board. It fixes Debian's ffmpeg encode, and TRY_FMT now reports real sizes (1920x1080 instead of 64x64 before the stream starts). But it breaks CIX's FFmpeg, which expects the old multi-plane NV12 layout:

| | Stock module | With gonciarz's patches |
|---|---|---|
| CIX FFmpeg encode (H.264 / HEVC) | PSNR 45.5 / 45.8 dB | PSNR 9.3 dB (garbage) |
| CIX FFmpeg decode to rawvideo | bit-exact | segfault |
| Debian ffmpeg encode | PSNR 9.3 dB (garbage) | PSNR 44.8 / 45.2 dB |
| Debian ffmpeg decode | bit-exact | bit-exact |

So if you encode with CIX's FFmpeg, as I do, stay on the stock module plus the guard patch. If you only use Debian's ffmpeg, GStreamer or a browser, gonciarz's patches are the better choice. The single-buffer-formats change is the one that matters either way.
