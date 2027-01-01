# Hardware video encode and decode (amvx)

The VPU needs CIX's out-of-tree `amvx` driver (GPL-2.0) and its firmware (`.fwb` files, closed).

Build the driver from CIX's upstream `cix_mainline_dev` branch with gonciarz's patches plus the ones in `driver-patches/`, and use FFmpeg master with the patches in `ffmpeg-patches/`. That combination was faster for both H.264 and HEVC encoding. CIX's FFmpeg only works with the unpatched driver.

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

I tested these four patches against FFmpeg master (`2f9b44c128`) and submitted them in [FFmpeg PR #27168](https://code.ffmpeg.org/FFmpeg/FFmpeg/pulls/27168).

1. `avcodec/v4l2_fmt: add P010`.
2. `avcodec/v4l2_context: prefer a raw format with the requested bit depth`, so 10-bit streams decode to P010 instead of NV12.
3. `avcodec/v4l2_context: reinit the capture queue when its layout changes`, which also fixes the odd-width failures with an unpatched driver.
4. `avcodec/v4l2_m2m_dec: queue a pending packet instead of returning EAGAIN`, which fixes "Assertion pkt failed" aborts during hardware transcodes (4 in 15 runs before, none in 30 after).

### Encoder levels

The driver labelled both 1080p30 and 4K30 HEVC as level 1. My [encoder patch](v4l2-levels.patch) estimates the level from resolution, frame rate and bitrate. I tested it on top of the four decoder patches in local build `3289340a11`. It’s separate from PR #27168.

Apply the patch with `git apply` in the FFmpeg tree. To override the automatic level, use `-level:v 123` for HEVC 4.1 or `-level:v 41` for H.264 4.1.

| Automatic level at 8 Mb/s | 1080p30 | 1080p60 | 4K30 | 4K60 |
|---|---:|---:|---:|---:|
| HEVC | 4 | 4.1 | 5 | 5.1 |
| H.264 | 4 | 4.2 | 5.1 | 5.2 |

I checked [the stream headers and decoded frame counts](../benchmarks/raw/2026-12-31/levels.txt). The H.264 defaults at 1080p30 and 4K30 were already correct. These tests don't establish full level compliance.

### Concurrent transcodes

I encoded 120 frames of the 8-bit [Crowd Run](https://media.xiph.org/video/derf/) clip at 1080p50. I used FFmpeg to decode [VP9 and 10-bit HEVC](../benchmarks/raw/2026-12-31/clips.txt) and CIX’s `mvx_decoder` for [AV1](../benchmarks/raw/2026-12-31/retry.txt). Every frame matched the software decoder’s output.

I repeated the HEVC clip 25 times to make a minute of video, then ran separate FFmpeg processes with the level patch. The VPU decoded HEVC and encoded H.264 at 8 Mb/s. A software filter converted P010 to NV12.

| Simultaneous MP4 outputs | Time to finish all outputs |
|---:|---:|
| 1 | 9.09 s |
| 2 | 19.36 s |
| 3 | 28.25 s |

Each output [decoded to 3,000 frames](../benchmarks/raw/2026-12-31/streams.txt). I ran each case once, without audio, subtitles or a media server.

FFmpeg [hung while writing the Matroska header](../benchmarks/raw/2026-12-31/trans1-0-excerpt.txt). On the short clip, [writing MP4 first worked](../benchmarks/raw/2026-12-31/retry.txt). I then ran `ffmpeg -i input.mp4 -c copy output.mkv`.

### Still missing

- No B-frames, rate-control mode, constant QP or HEVC profile options in the mainline v4l2m2m encoder.
- The driver loses the end-of-stream signal when no output buffer is queued, so ffmpeg can hang after an encoder error.
- No zero-copy path in mainline FFmpeg for this decoder.
- This FFmpeg build has no `av1_v4l2m2m` decoder.
- 10-bit encode and the VP8, MPEG-2 and JPEG paths are untested.

The 1084-line height padding some people see comes from Chromium changes in the ncz-os copy of the driver, not from CIX's upstream source. A driver built from upstream decodes at 1080.

The test scripts are in `scripts/`. The rest of this page covers the stock driver and CIX's FFmpeg.

## CIX's VA-API driver

CIX publishes a VA-API driver, [cix_vaapi](https://github.com/cixtech/cix_vaapi), and the [Media Engine](https://github.com/cixtech/cix_media_engine) library (libcme) it uses for video processing. Both are Apache-2.0. The `cix-vaapi` 2.0.0 package in CIX's trixie apt pool (March 2026) offers only H.264 and HEVC. The 2026Q2 source adds VP9, AV1 and a video processing entry point. I tested both with Debian's ffmpeg 7.1.5 and with CIX's own FFmpeg 7.1.2 package. My FFmpeg master build has no VA-API, so it isn't in these results.

The short version: it doesn't work with the patched driver above, and where it does work it's slower than v4l2m2m at the same quality. I'm staying with v4l2m2m.

### Setup problems

- cix_vaapi drives amvx through the same V4L2 devices, but it asks for NV12 as two planes. With gonciarz's single-buffer change the driver answers with one plane, cix_vaapi then reports a chroma pitch of zero, and FFmpeg aborts on an assertion. The ncz-os stock module fails too: its padded capture height makes the firmware write past cix_vaapi's buffers ("MMU ABORT"). It only worked with plain upstream `cix_mainline_dev` plus `amvx-rmmod-guard.patch`, which uses the same layout as CIX's FFmpeg.
- libva wants a DRM device even though cix_vaapi never uses it. An unprivileged container without `/dev/dri` needs one passed through. For testing I used a three-line `LD_PRELOAD` library that tells libva any file descriptor is a render node.
- The 2026Q2 source doesn't build against any published libva. Its AV1 code uses a `VADecPictureParameterBufferAV1Ext` type that is neither in Debian's libva nor in CIX's own libva 2.22.1 package. I stubbed it out to build the rest.

### Decode

Plain upstream driver, every frame compared with the software decoder:

| | Debian ffmpeg 7.1.5 | CIX FFmpeg 7.1.2 |
|---|---|---|
| H.264 1080p and 854x480 | bit-exact | bit-exact |
| HEVC 8-bit and 10-bit | fails ("SPS is missing") | bit-exact, with the driver built against CIX's libva 2.22.1 |
| VP9 profile 0 | bit-exact (2026Q2 build) | not offloaded |
| AV1 | hangs or fails | not offloaded |

HEVC goes through a CIX-only extension: the application has to pass the raw SPS in a `VASequenceParameterBufferType` buffer, which only CIX's libva and FFmpeg know about. AV1 needs the missing type mentioned above. The hardware isn't the problem. CIX's `mvx_decoder` test tool decodes H.264, HEVC, VP9 and AV1 (a two-tile stream included) bit-exact through V4L2.

### Encode

120 frames of testsrc2, CBR with an 8 Mb/s target, GOP 120, best of three valid runs, same host load. The VA-API column uses Debian's ffmpeg on the plain upstream driver. The v4l2m2m column uses FFmpeg master on the patched driver.

| | VA-API | v4l2m2m |
|---|---|---|
| H.264 1080p | 250 fps, 44.58 dB | 420 fps, 44.61 dB |
| HEVC 1080p | 285 fps, 46.04 dB | 344 fps, 46.04 dB |
| H.264 4K | 69 fps, 37.74 dB | 122 fps, 37.57 dB |
| HEVC 4K | 85 fps, 39.27 dB | 104 fps, 39.27 dB |

- CBR, VBR and constant QP all work. CBR and VBR land within 5% of the target (8.0 Mb/s at 1080p, 8.4 Mb/s for H.264 at 4K), where v4l2m2m HEVC overshoots by about 10%.
- B-frames don't work. The driver reports a single reference list, so FFmpeg quietly ignores `-bf` and every stream is I and P frames. The hardware can do them: CIX's `mvx_encoder` with two B-frames gains 0.8 dB for H.264 (44.61 to 45.40 dB) and nothing for HEVC (46.04 dB both).
- CIX's FFmpeg package has VA-API decode but no `h264_vaapi` or `hevc_vaapi` encoder. So no single FFmpeg here can do an HEVC to H.264 transcode entirely through VA-API.

### Transcode

Same size, H.264 to HEVC, 8 Mb/s target (actual HEVC output was 8.78 to 8.84 Mb/s from v4l2m2m and 8.05 to 8.10 Mb/s from VA-API, so these compare equal targets, not equal actual bitrates):

- Passing decoded surfaces straight to the encoder (the zero-copy path) failed on every run after 10 to 40 frames with "Failed to get free buffer from capture port", even with 16 extra surfaces. The 1080p output was also 1920x1088.
- Downloading and re-uploading each frame works: 240 fps at 3.3 ms of CPU per frame for 1080p, and 42 fps at 18 to 24 ms for 4K. v4l2m2m managed 274 fps at 1.7 ms, and 56 fps at 9 to 11 ms.
- Quality was identical: 47.0 dB at 1080p and 40.9 dB at 4K for both. The decoded output matched frame for frame, so the firmware made the same coding decisions through both APIs.

### Scaling

`scale_vaapi` fails with "output surface not found", because cix_vaapi's processing path only accepts output surfaces created through its own DRM PRIME export. libcme's own resize test works, but it picks the CPU backend (libyuv): 1.5 ms per 4K to 1080p NV12 frame, with output identical to FFmpeg's `area` scaler. Its OpenCL backend on the Mali takes over for combined resize, colour conversion and flip (4K NV12 to 1080p RGB in 4.4 ms), which is aimed at AI pre-processing rather than video.

### CIX's unit tests

The VPU and VA-API parts of [cix_opensource__cix_unit_test](https://github.com/cixtech/cix_opensource__cix_unit_test) (branch `cix_p1_k6.6_master`) pass on the plain upstream driver. `cix_vaapi_test`'s decoded H.264, HEVC 8-bit and 10-bit and VP9 frames all match the software decoder's frames as a set, but for H.264 and HEVC only 81 and 76 of the 300 frames came out in the same position, so display order needs checking separately. The libcme capability, mode and resize tests pass. The repo has no reference numbers to compare against.

The scripts for these runs are `scripts/vaenc.sh`, `vaxcode.sh` and `vadec.sh`.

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

For automatic rebuilds on kernel updates, use the DKMS package in [dkms/](dkms/README.md); otherwise rebuild after every kernel change. After the reboot `/dev/video0` is the decoder (`mvxdec`) and `/dev/video1` the encoder (`mvxenc`).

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

The single-buffer-formats change determines which FFmpeg build you can use. Keep the stock buffer layout for CIX’s FFmpeg and use the patched layout for mainline FFmpeg.
