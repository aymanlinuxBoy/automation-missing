#!/bin/bash

#Run nvidia-smi and capture output
output=$(nvidia-smi --query-gpu=index,name,utilization.gpu,utilization.memory,temperature.gpu --format=csv,noheader,nounits 2>&1)
exit_code=$?

# Check if nvidia-smi ran successfully
if [[ $exit_code -ne 0 ]]; then
  echo "CRITICAL: Failed to execute nvidia-smi. Error: $output"
  exit 2
fi

# Initialize variables
critical=false
bad_gpus=()

# Parse the output line by line
while IFS=',' read -r index name gpu_util mem_util temp; do
  gpu_util=$(echo $gpu_util | xargs) # Trim whitespace
  mem_util=$(echo $mem_util | xargs)
  temp=$(echo $temp | xargs)

  # Example conditions:
  # - GPU utilization < 5%
  # - Memory utilization < 10% or > 90%
  # - Temperature > 85°C
  #if [[ $gpu_util -lt 5 || $mem_util -lt 10 || $mem_util -gt 90 || $temp -gt 85 ]]; then
  if [[ $mem_util -gt 95 || $temp -gt 85 || $gpu_util -gt 100 ]]; then
    critical=true
    bad_gpus+=("GPU $index ($name): GPU Util=$gpu_util%, Mem Util=$mem_util%, Temp=$temp°C")
  fi
done <<< "$output"

# Determine exit status
if $critical; then
  echo "CRITICAL: Issues detected in GPUs:"
  for gpu in "${bad_gpus[@]}"; do
    echo "  - $gpu"
  done
  exit 2
else
  echo "OK: All GPUs are healthy"
  exit 0
fi

