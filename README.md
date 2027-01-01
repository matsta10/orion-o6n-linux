# Linux on the Radxa Orion O6N

I wanted to run llama.cpp on the Orion O6N's Mali-G720 and stay close to mainline Linux. At the time, the latest stable [Radxa OS image](https://github.com/radxa-build/radxa-orion-cix-p1/releases/tag/rsdk-r1) was from December 2025 and used [Linux 6.6.89](https://github.com/radxa-build/radxa-orion-cix-p1/releases/download/rsdk-r1/radxa-orion-cix-p1_bookworm_gnome_r1.manifest). The last [Sky1 Linux](https://github.com/orgs/Sky1-Linux/repositories) updates I could find were from March 2026.

I combined drivers and patches from GitHub and the Radxa forums on Linux 7.3.6, tuned llama.cpp for the GPU and fixed a 4K transcoding bug in FFmpeg.

> My board [reset under load](hardware.md) on a 30 W USB-C port with a 12 V trigger cable. A dedicated 12 V barrel supply fixed it. [Radxa recommends at least 65 W](https://docs.radxa.com/en/orion/o6n).

## Results

### llama.cpp on the Mali-G720

With Debian 13's stock Mesa drivers, llama.cpp fell back to the CPU. With CIX's Vulkan driver I could run Qwen3.6-35B-A3B on the GPU, but it processed a 512-token prompt at just **5.51 tokens/s**. My [patched build](llama.cpp/#31-december-build) reached **96.19 tokens/s**, 43% faster than all eight Cortex-A720 cores. Text generation went from **10.90 to 16.85 tokens/s**, 15% ahead of the CPU.

![Qwen3.6, Qwen4 TableFree and MiniCPM5 on the Orion O6N. Qwen3.6 led prompt processing at 96.19 tokens/s. Qwen4 reached 79.45 and MiniCPM5 reached 94.24.](benchmarks/orion-progress.svg)

The **17.5×** figure compares against upstream Vulkan at its default settings. [Switching off cooperative matrices](benchmarks/raw/2026-12-26-coopmat/) brought upstream to 13.67 tokens/s. The patched build is still **7×** as fast. It uses integer dot products and processes 16 tokens at a time in the Q4_0 expert kernel.

Both [Qwen4 TableFree models](benchmarks/#31-december-2026) use Q4_0. Changing just the output layer from Q6_K to Q4_0 lifted generation from 11.95 to 12.91 tokens/s. I kept Qwen3.6 on the Orion because it still generated **31% more tokens per second**.

I also fixed a memory spike that could kill `llama-server` on a 64-token prompt. The patched server completed [448 requests across four slots](benchmarks/#memory-and-stability) in 30 minutes.

<details>
<summary>Long prompts, server timings and how to repeat the tests</summary>

I normally use four slots of 8,192 tokens each. With all 32,768 tokens in one slot, [a 32,736-token prompt and a 16-token reply](benchmarks/#context-and-concurrency) took 13 min 18 s. When I split the context between two clients, their simultaneous 16k requests took about 9½ minutes each.

In a [separate server test](benchmarks/#qwen36-in-llama-server) with an earlier GPU build, a 14,719-token document took 4 min 29 s on the GPU and 4 min 52 s on the faster CPU build. The CPU was quicker on a 25-token prompt (1.4 s vs 4.7 s).

[Boiling Steam](https://boilingsteam.com/radxa-orion-o6n-review/) saw 8–9 tokens/s in Vulkan chat. I got roughly twice that in `llama-bench`, though the tests differ.

I used the same Q4_0 file for each model across builds. Upstream needed a fix to load Qwen. Its Vulkan code was unchanged. See the [CPU and Vulkan baselines](benchmarks/#23-december-2026) and [Q4_0 kernel results](benchmarks/#31-december-2026) for build details and raw logs.

Set `VK_DRIVER_FILES` and `LD_LIBRARY_PATH` as shown in the [GPU guide](gpu/#userspace-in-the-container). Replace `model.gguf` with the path to your model.

```sh
llama-bench -m model.gguf -ngl 99 -fa 1 -p 512 -n 128 -r 3         # GPU
llama-bench -m model.gguf -ngl 99 -fa 1 -p 1024 -n 0 -d 8192 -r 3   # GPU, 8k context
taskset -c 0,1,6-11 llama-bench -m model.gguf -ngl 0 -t 8 -fa 1 -p 512 -n 128 -r 3   # CPU, eight A720 cores
```

</details>

### Hardware video

I compared CIX's FFmpeg 7.1.2 and stock driver with [patched FFmpeg master and amvx](vpu/#mainline-ffmpeg-vs-cixs-ffmpeg). Figures are frames per second, best of three. Allow about 10% variation on a busy host.

| Test | CIX | Patched | Change |
|---|---:|---:|---:|
| H.264 encode, 1080p | 427 | 535 | **+25%** |
| H.264 encode, 4K | 116 | 133 | **+15%** |
| HEVC encode, 1080p | 410 | 475 | **+16%** |
| HEVC encode, 4K | 106 | 117 | **+10%** |
| H.264 decode, 1080p | 719 | 887 | **+23%** |
| H.264 decode, 4K | 178 | 175 | −2% |
| HEVC decode, 1080p | 765 | 1,037 | **+36%** |
| HEVC decode, 4K | 198 | 225 | **+14%** |

CIX's build transcoded 4K HEVC to H.264 at 69 fps but added four rows of pixels (3840×2164). The patched build kept the original 3840×2160 at **87 fps** and finished all 30 runs without aborting.

I ran [three simultaneous transcodes](vpu/#concurrent-transcodes) of the same one-minute 1080p50 clip from 10-bit HEVC to H.264. All three finished in **28.25 seconds** and each output decoded to 3,000 frames.

CIX enabled B-frames by default and scored slightly higher on [1080p H.264 encode quality](vpu/).

## My setup

I ran both sets of benchmarks in an unprivileged Debian 13 container on Proxmox VE.

| Orion O6N (CIX P1) | Configuration |
|---|---|
| Boot | BIOS 1.3.3 in ACPI mode. Suspend is untested. |
| Kernel | Linux 7.3.6 with [89 CIX patches and 15 Armbian patches](kernel/#sources) |
| GPU compute | Mali-G720 MC10 through CIX's kbase r53p0 (built out of tree) and the r54p1 Vulkan driver |
| GPU clocks | 1 GHz during benchmarks with the [`performance` governor](gpu/#the-devfreq-governor) |
| RAM | 32 GB at 6400 MT/s |
| Display | DP-2 to JetKVM over HDMI via `linlon_dp` and `trilin_dpsub` |
| Audio | ALSA detects three I2S devices on `cix_sky1`. Playback is untested. |
| NPU | Tested YOLOv8n and MobileNetV2 with CIX's INT8 models |

## Known issues

- **Reboot when changing GPU drivers.** Switching kbase from r54p1 to r53p0 without rebooting caused a kernel panic. I had to power-cycle the board.
- **Don't unload the stock `amvx` module.** On my board `rmmod amvx` triggered a kernel oops and `panic_on_oops` rebooted the host. I could unload and reload it safely with the [guard patch](vpu/amvx-rmmod-guard.patch).
- **Watch host memory.** On this setup, [Mali allocations bypass the LXC memory limit](proxmox/#gpu-memory-ignores-the-containers-memory-limit). Even one large model has exhausted the host’s RAM, so I run a [watchdog](proxmox/).
- For automatic rebuilds after kernel updates, set up DKMS for the [GPU](gpu/dkms/) and [VPU](vpu/dkms/). Otherwise rebuild both by hand.
- Use [patched FFmpeg master](vpu/) with the patched `amvx` driver. [CIX's FFmpeg 7.1.2 produced corrupt video](benchmarks/#stock-vs-gonciarzs-patches-23-december) with the patched driver.

<details>
<summary>PanVK and VPU clock scaling</summary>

Mesa 26.3.1's PanVK found the G720, but [Qwen3-4B generated just 0.7 tokens/s](benchmarks/#qwen3-4b-panvk-vs-cix-blob-vs-patched-1-december) and I saw Panthor timeouts during prompt processing.

On ACPI boots the VPU driver loads before the SCMI performance domain is ready, so clock scaling stays off. [Encode speeds](benchmarks/#vpu-dvfs-governors-23-december) matched what I got with the `performance` governor.

</details>

## Quick start

1. [Set the BIOS to ACPI mode](hardware.md).
2. [Build the kernel](kernel/) with `kernel/config-7.3.6-cix4`. Install the image and headers, and keep the old kernel in GRUB. If `/boot` is on LVM, check the [GRUB fallback notes](kernel/#grub-on-lvm-grub-reboot-doesnt-fall-back) before rebooting.
3. [Install the GPU driver](gpu/) and firmware on the host. Blacklist Panthor and set the GPU governor to `performance`.
4. [Build the patched VPU driver](vpu/) and install its firmware on the host.
5. [Pass the GPU and VPU devices through to the container](proxmox/) and set up the memory watchdog.
6. [Build llama.cpp with Vulkan](llama.cpp/) and [build FFmpeg with the video patches](vpu/) in the container. Check that llama.cpp reports the Mali-G720 and that `test-backend-ops` passes on Vulkan.

### Firmware and userspace drivers

- `mali_csffw.bin` (GPU firmware) and the r54p1 userspace (`libmali.so`): `cix-gpu-umd_2.0.0_arm64.deb` from [radxa-pkg/cix-prebuilt, release 26Q2-2607](https://github.com/radxa-pkg/cix-prebuilt/releases/tag/26Q2-2607).
- The VPU firmware (`*.fwb`): `firmware-binaries/` in [cixtech/cix_opensource__vpu_driver](https://github.com/cixtech/cix_opensource__vpu_driver).

## Upstream

The llama.cpp maintainers [merged my Mali optimisation](https://github.com/ggml-org/llama.cpp/pull/33704). [PR #34771](https://github.com/ggml-org/llama.cpp/pull/34771) tunes cooperative matrices on Mali.

[CIX's mainline roadmap](https://github.com/cixtech/linux-mainline/wiki) lists the VPU under “Won't do”, so this build uses the out-of-tree [amvx driver](vpu/).

I [submitted the amvx unload fix](https://github.com/cixtech/cix_opensource__vpu_driver/pull/16) and [posted my test results](https://github.com/cixtech/cix_opensource__vpu_driver/issues/12#issuecomment-7992338716). I also [posted a stride fix](https://github.com/gonciarz/gentoo-radxa-orion-o6n/issues/3) for video widths that aren't multiples of 64 and [flagged it with CIX](https://github.com/cixtech/cix_opensource__vpu_driver/issues/13#issuecomment-7995905822).

[FFmpeg PR #27168](https://code.ffmpeg.org/FFmpeg/FFmpeg/pulls/27168) contains my [four patches](vpu/ffmpeg-patches/) for 10-bit P010 output and V4L2 decoding. I also [asked CIX for its FFmpeg 7.1.2 source](https://github.com/cixtech/cix_ffmpeg/issues/1).

## Credits

- [cixtech/cix-linux-main](https://github.com/cixtech/cix-linux-main): CIX's patches for mainline Linux.
- [Armbian](https://github.com/armbian/build): the `cix-7.3` fixes, by Igor Pecovnik and jbuck2005 among others.
- [minisforum-cix-p1-repo/cix_opensource__gpu_kernel](https://github.com/minisforum-cix-p1-repo/cix_opensource__gpu_kernel): the kbase source.
- [ncz-os/meta-cix](https://gitlab.com/ncz-os/meta-cix) and [ncz-os/cix-installer](https://gitlab.com/ncz-os/cix-installer): the kbase port patches for newer kernels and the VPU driver source I built from.
- [cixtech/cix_opensource__vpu_driver](https://github.com/cixtech/cix_opensource__vpu_driver): the amvx driver.
- gonciarz, for the amvx patches in [gonciarz/gentoo-radxa-orion-o6n](https://github.com/gonciarz/gentoo-radxa-orion-o6n) and the [forum thread](https://forum.radxa.com/t/patches-for-cixs-vpu-driver/31938).
- [radxa-pkg/cix-prebuilt](https://github.com/radxa-pkg/cix-prebuilt): the GPU userspace and firmware packages.
- The CIX engineer's tile tips in the Radxa forum ["does Vulkan work" thread](https://forum.radxa.com/t/does-vulkan-work/27130/26), and [llama.cpp#17783](https://github.com/ggml-org/llama.cpp/issues/17783).
- willy on the Radxa forum, for the [memory bandwidth numbers](https://forum.radxa.com/t/llama-cpp-benchmarks/27813/11).
- [llama.cpp](https://github.com/ggml-org/llama.cpp), and [bartowski](https://huggingface.co/bartowski) for the Qwen3.6 GGUF.

## Licence

The kernel module patches (`gpu/kbase-7.3-fixes.patch`, `vpu/amvx-rmmod-guard.patch`) are GPL-2.0, like the drivers they patch. The kernel configs in `kernel/` are under the kernel's GPL-2.0. The llama.cpp patches are MIT, like llama.cpp. Everything else (scripts, service files, docs) is MIT, see `LICENSE`.
