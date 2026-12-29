# Proxmox VE: GPU and VPU in an LXC container

The board runs Proxmox VE with the [patched kernel](../kernel/). llama.cpp and the VPU encoder run in an unprivileged Debian 13 container. The host loads `mali_kbase` and `amvx` (see `gpu/` and `vpu/`), and the container gets the device nodes.

## Passthrough

`ct-gpu-vpu.conf` has the lines. In short:

```sh
pct set <ctid> -dev4 /dev/mali0,mode=0666 -dev5 /dev/dma_heap/system,mode=0666 \
               -dev2 /dev/video0,mode=0666 -dev3 /dev/video1,mode=0666
```

The CIX Vulkan driver needs `/dev/dma_heap/system` as well as `/dev/mali0`. No `lxc.cgroup2` or `lxc.mount.entry` lines are needed.

When you switch the host from panthor to kbase, remove any `devN` line for `/dev/dri/renderD128` or `/dev/dri/card1`. Those nodes disappear, the container then fails to start at boot, and `pct` refuses to edit the config while they're missing. If that happens, edit `/etc/pve/lxc/<ctid>.conf` directly.

## GPU memory ignores the container's memory limit

Memory that the Mali driver maps for the GPU isn't charged to the container's memory cgroup. With a 24 GB container limit on a 32 GB host, llama.cpp still pinned about 20 GB of model weights through the GPU and pushed the host into a global OOM. `memory:` in the container config doesn't protect the host or the other guests.

What I do about it:

- **One model on the GPU at a time.** Loading a second model has crashed the host. Even with only Ornith loaded, the host stalled for hours during a test with four parallel slots.
- **Wait for memory to come back.** After stopping a GPU process, wait until it has exited and `free` on the host shows the memory again before loading another model. `pkill` followed straight away by a new model load hung the host once.
- **Run the watchdog on the host.** [`llm-memwd.sh`](llm-memwd.sh) subtracts `CmaFree` from `MemAvailable`. During the Ornith stall, about 1.34 GB of the 1.37 GB free was reserved for contiguous allocations. The old watchdog counted it and never triggered. Below 1,000 MiB (`LIMIT_MB`), the script sends `SIGKILL` to **every process named `llama-server` on the host and in its containers**.
- **Make the LLM server the OOM killer's first choice.** In the container, a systemd drop-in for the server unit:

  ```ini
  # /etc/systemd/system/llama-server.service.d/oom.conf
  [Service]
  OOMScoreAdjust=1000
  ```

- **Test scripts that stop the production server** should restore it on exit (`trap restore EXIT`), so an aborted test doesn't leave it down.

```sh
# on the host
cp llm-memwd.sh /usr/local/bin/ && chmod +x /usr/local/bin/llm-memwd.sh
cp llm-memwd.service /etc/systemd/system/
systemctl daemon-reload
systemctl enable llm-memwd && systemctl restart llm-memwd
```

## Don't start models at boot

A container's model server that is enabled at boot loads 20-odd GB as soon as the host comes up, alongside everything else starting. That caused OOM hangs after reboots here. I keep the server unit disabled and start it by hand when I need it.
