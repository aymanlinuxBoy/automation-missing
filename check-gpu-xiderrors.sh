#!/usr/bin/bash

# Initialize variables for warning and critical thresholds
#OK_THRESHOLD=0

# Get the GPU count using nvidia-smi
xid_errors=$(sudo dmesg | grep -i 'NVRM: Xid' | wc -l)

# Check GPU count against thresholds
if [[ $xid_errors -gt 0 ]]; then
  echo "CRITICAL: XID Errors found in dmesg"
  exit 2  # CRITICAL
else
  echo "OK: No XID Errors found in dmesg"
  exit 0  # OK
fi

