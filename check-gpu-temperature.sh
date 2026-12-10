#!/bin/bash
# Default thresholds (override via arguments)
warning_threshold=${1:-70}  # Warning threshold, default 70
critical_threshold=${2:-90} # Critical threshold, default 90

output=$(nvidia-smi --query-gpu=temperature.gpu --format=csv,noheader,nounits)

# Check if nvidia-smi succeeded
if [ $? -ne 0 ]; then
  echo "CRITICAL: Unable to run nvidia-smi"
  exit 2
fi

for gpu_temp in $(echo $output | sort -nr)
do
    if [ "$gpu_temp" -ge "$critical_threshold" ]
        then echo "CRITICAL: GPU temperature above critical threshold"
            exit 2
    elif [ "$gpu_temp" -gt "$warning_threshold" ]
        then echo "WARNING: GPU temperature above warning threshold"
            exit 1
    fi
done

echo "OK: All GPUs below warning threshold"
exit 0

