#!/bin/bash

# Default thresholds (override via arguments)
warning_threshold=${1:-75}  # Warning threshold, default 75%
critical_threshold=${2:-90} # Critical threshold, default 90%

# Query GPU memory utilization
output=$(nvidia-smi --query-gpu=index,memory.used,memory.total --format=csv,noheader,nounits)

# Check if nvidia-smi succeeded
if [ $? -ne 0 ]; then
  echo "CRITICAL: Unable to run nvidia-smi"
  exit 2
fi

# Process each GPU's memory utilization
exit_code=0
while IFS=',' read -r index memory_used memory_total; do
  memory_utilization=$((memory_used * 100 / memory_total))

  if [ $memory_utilization -ge $critical_threshold ]; then
    echo "CRITICAL: GPU $index memory utilization is ${memory_utilization}%"
    exit_code=2
  elif [ $memory_utilization -ge $warning_threshold ]; then
    echo "WARNING: GPU $index memory utilization is ${memory_utilization}%"
    exit_code=1
  else
    echo "OK: GPU $index memory utilization is ${memory_utilization}%"
  fi
done <<< "$output"

exit $exit_code

