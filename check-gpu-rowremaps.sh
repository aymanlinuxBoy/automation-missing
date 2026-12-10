#!/bin/bash

# Check if nvidia-smi command is available
if ! command -v nvidia-smi &> /dev/null; then
    echo "CRITICAL: nvidia-smi command not found"
    exit 2
fi

# Initialize variables
error_found=0
num_gpus=$(nvidia-smi --query-gpu=name --format=csv,noheader | wc -l)

# Loop over each GPU and check for row remap errors
for ((i=0; i<$num_gpus; i++)); do
    # Get GPU name
    gpu_name=$(nvidia-smi --query-gpu=name --format=csv,noheader,nounits --id=$i)

    # Get remapped rows information
    remap_info=$(nvidia-smi -q -i $i | grep -A 5 'Remapped Rows')

    # Extract values for remap checks
    correctable=$(echo "$remap_info" | grep 'Correctable Error' | cut -d ':' -f 2 | xargs)
    uncorrectable=$(echo "$remap_info" | grep 'Uncorrectable Error' | cut -d ':' -f 2 | xargs)
    pending=$(echo "$remap_info" | grep 'Pending' | cut -d ':' -f 2 | xargs)
    failure=$(echo "$remap_info" | grep 'Remapping Failure Occurred' | cut -d ':' -f 2 | xargs)

    # Set defaults for missing values
    correctable=${correctable:-0}
    uncorrectable=${uncorrectable:-0}
    pending=${pending:-No}
    failure=${failure:-No}

    # Check for any remap errors and set the status accordingly
    if [ "$correctable" -eq 0 ] && [ "$uncorrectable" -eq 0 ] && [ "$pending" == "No" ] && [ "$failure" == "No" ]; then
        #echo "GPU $i ($gpu_name): No row remap errors."
        error_found=0
    else
        #echo "GPU $i ($gpu_name): Row remap errors detected!"
        error_found=1  # Set error flag for Sensu critical alert
    fi
done

# Exit with the appropriate code for Sensu
if [ "$error_found" -eq 1 ]; then
    echo "CRITICAL: One or more GPUs have row remap errors."
    exit 2  # CRITICAL for Sensu
else
    echo "OK: No row remap errors on any GPU."
    exit 0  # OK for Sensu
fi

