# Hardware notes

Tested board: Radxa Orion O6N, CIX P1 (Sky1), 32 GB RAM. The DP-2 output drives a JetKVM over HDMI, which is also the console.

## Power: use a 12 V barrel supply, not USB-C PD

The board warm-reset under all-core load, with nothing in any log. llama.cpp on 8 cores (SVE2/i8mm matmul) at stock clocks (2.2 to 2.6 GHz) set it off every time. I lost a day treating it as a kernel, memory or firmware bug, and capped the A720 cores at 2.1 GHz as a workaround.

It was power. The board was on one port of a multi-port USB-C PD charger through a 12 V trigger cable, which allows at most 30 W per port. Radxa recommends 65 W or more. On a dedicated 12 V brick into the DC barrel jack (5.5 x 2.5 mm, no PD involved) it has run uncapped since: 30 back-to-back pp512 runs on Qwen3-4B and 10 runs of gemma-4-26B with all guests up, no resets. Qwen3-4B pp512 also went from 48.5 to 51.6 t/s without the cap ([benchmarks](benchmarks/README.md#cpu-baselines-and-the-power-supply)).

If yours resets under load, check the power supply first.

## BIOS

- Version 1.3.3 (release date 2026-11-23).
- Device Manager > O/S Hardware Description Selection: **ACPI**. CIX's kernel patches and everything here assume ACPI. The GPU appears as `CIXH5000`.
- For Debian 13 with Linux 7.0-rc5, [Radxa](https://docs.radxa.com/en/orion/o6n/other-os/debian13) also recommends **Device Manager > Platform Configuration > Compliance Configuration > Enable ACPI SCMI**. I haven't tested whether this affects VPU clock scaling on 7.3.6.
- Memory Data Rate: set to **6400**. It trained fine and has been stable here.
- The setup has no CPU voltage or clock options and no power-on-after-loss option.

## Memory bandwidth

Expect about 40 GB/s from the CPU and 40 to 49 GB/s from the GPU (clpeak), not the 96 GB/s on the spec sheet. For the CPU, the limit looks like the path from the CPU cluster through the interconnect. I haven't proven what limits GPU-only decode. These figures are from before the switch to DDR 6400. The individual results are in [benchmarks/](benchmarks/README.md#memory-bandwidth-and-gpu-peak-2-december).

### Going past 40 GB/s

A Radxa forum post, [Breaking the 40 GB/s Wall](https://forum.radxa.com/t/breaking-the-40-gb-s-wall-50-5-gb-s-cpu-72-gb-s-cpu-gpu-glitch-free-1-5-ghz-mali-g720-daily-oc-recipe/32007), traces the limit to two bottlenecks. The memory controller's default divider leaves part of the LPDDR5 bandwidth unused, which is why setting DDR 6400 in the BIOS barely changes CPU bandwidth. The CI-700 interconnect, at its stock 1500 MHz, then caps 8-core CPU reads at about 40 GB/s and starves the GPU when both read at once.

With patched firmware (6400 MT/s with the divider unlocked, CI-700 at 1900 MHz and every voltage rail at 980 mV or less), the author reports 50.5 GB/s from the CPU, about 72 GB/s from the CPU and GPU together, and the Mali running at 1.5 GHz. They didn't publish LLM results.

I haven't tried it. It means patching the firmware by hand, and the author advises against attempting it without an external 1.8 V SPI flash programmer to recover a board that won't boot. LLM decode wouldn't scale one for one either: an older estimate from bytes per token put Qwen3.6 decode at about 25 GB/s here (not a hardware counter measurement), and much of the remaining time looked to go on small MoE kernels rather than bandwidth.

## NPU

I tested CIX's INT8 models on Linux 7.3.6 with the Zhouyi NPU driver 6.2.0. YOLOv8n detected the same classes as the CPU on both test images. MobileNetV2 returned the same top five labels. I haven't tested an LLM on the NPU.
