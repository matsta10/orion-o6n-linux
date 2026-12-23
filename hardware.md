# Hardware notes

Tested board: Radxa Orion O6N, CIX P1 (Sky1), 32 GB RAM. The DP-2 output drives a JetKVM over HDMI, which is also the console.

## Power: use a 12 V barrel supply, not USB-C PD

The board warm-reset under all-core load, with nothing in any log. llama.cpp on 8 cores (SVE2/i8mm matmul) at stock clocks (2.2 to 2.6 GHz) set it off every time. I lost a day treating it as a kernel, memory or firmware bug, and capped the A720 cores at 2.1 GHz as a workaround.

It was power. The board was on one port of a multi-port USB-C PD charger through a 12 V trigger cable, which allows at most 30 W per port. Radxa recommends 65 W or more. On a dedicated 12 V brick into the DC barrel jack (5.5 x 2.5 mm, no PD involved) it has run uncapped since: 30 back-to-back pp512 runs on Qwen3-4B and 10 runs of gemma-4-26B with all guests up, no resets. Qwen3-4B pp512 also went from 48.5 to 51.6 t/s without the cap ([benchmarks](benchmarks/README.md#cpu-baselines-and-the-power-supply)).

If yours resets under load, check the power supply first.

## BIOS

- Version 1.3.3 (release date 2026-11-23).
- Device Manager > O/S Hardware Description Selection: **ACPI**. CIX's kernel patches and everything here assume ACPI. The GPU appears as `CIXH5000`.
- Memory Data Rate: set to **6400**. It trained fine and has been stable here.
- The setup has no CPU voltage or clock options and no power-on-after-loss option.

## Memory bandwidth

Expect about 40 GB/s from the CPU and 40 to 49 GB/s from the GPU (clpeak), not the 96 GB/s on the spec sheet. The limit is the link between the CPU cluster and the interconnect. This sets the ceiling for LLM decode on both. These figures are from before the switch to DDR 6400. The individual results are in [benchmarks/](benchmarks/README.md#memory-bandwidth-and-gpu-peak-2-december).

## NPU

Not tried. From what I read it manages about 24 GB/s with no 4-bit weight path, so it doesn't look useful for LLMs.
