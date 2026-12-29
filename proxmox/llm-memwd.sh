#!/bin/bash
# Runs on the Proxmox host. Mali GPU memory is not charged to the container's
# memory limit, so a big model can push the whole host into a global OOM.
# Discount free CMA pages. Kill all llama-server processes below LIMIT_MB (MiB).
LIMIT_MB=${LIMIT_MB:-1000}
while true; do
  a=$(awk '
    /^MemAvailable:/ { available = $2 }
    /^CmaFree:/      { cma = $2 }
    END {
      if (available !~ /^[0-9]+$/) exit 1
      print int((available - cma) / 1024)
    }
  ' /proc/meminfo) || exit 1
  if [ "$a" -lt "$LIMIT_MB" ]; then
    pkill -9 -x llama-server && echo "$(date '+%F %T') killed llama-server at ${a} MiB (MemAvailable - CmaFree)" >> /var/log/llm-memwd.log
    sleep 10
  fi
  sleep 0.5
done
