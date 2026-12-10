#!/bin/bash

# Initialize a flag to track the overall NVLink status across all GPUs
error_found=false

# Get the number of GPUs
num_gpus=$(nvidia-smi --query-gpu=name --format=csv,noheader | wc -l)

# Loop through each GPU and check NVLink status
for ((gpu=0; gpu<$num_gpus; gpu++)); do
    # Get the GPU name
    gpu_name=$(nvidia-smi --query-gpu=name --format=csv,noheader,nounits --id=$gpu)

    #echo "Checking NVLink for GPU $gpu ($gpu_name)"

    # Get NVLink status for the current GPU
    nvlink_info=$(nvidia-smi nvlink -i $gpu)

    # Initialize flag to track NVLink status for this GPU
    all_links_working=true

    # Loop through each NVLink and check if it's active
    while read -r line; do
        if [[ "$line" == Link* ]]; then
            link_number=$(echo $line | awk '{print $2}' | tr -d :)
            throughput=$(echo $line | awk '{print $3, $4}')

            if [[ "$throughput" == "0.000 GB/s" ]]; then
                echo "  Link $link_number: INACTIVE"
                all_links_working="false"
                error_found="true"  # Set error flag if any link is inactive
            else
                echo "  Link $link_number: ACTIVE ($throughput)"
            fi
        fi
    done <<< "$nvlink_info"

done

# Set the exit code based on the presence of any NVLink errors
if [ "$error_found" == "true" ]; then
    echo "CRITICAL: One or more NVLinks are down."
    exit 2  # CRITICAL status
else
    echo "OK: All NVLinks are functioning correctly."
    exit 0  # OK status
fi

