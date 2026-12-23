#!/bin/bash
# Runs on the Proxmox host. Mali GPU memory is not charged to the container's
# memory limit, so a big model can push the whole host into a global OOM.
# This kills llama-server (in any container) when host MemAvailable drops
# below LIMIT_MB, before the kernel OOM killer picks something else.
LIMIT_MB=${LIMIT_MB:-1000}
while true; do
  a=$(awk '/MemAvailable/{print int($2/1024)}' /proc/meminfo)
  if [ "$a" -lt "$LIMIT_MB" ]; then
    pkill -9 -x llama-server && echo "$(date '+%F %T') killed llama-server at ${a}MB" >> /var/log/llm-memwd.log
    sleep 10
  fi
  sleep 0.5
done
