#!/bin/bash

export KUBECONFIG=kubeconfig.yaml

# Define the namespace to check
NAMESPACE=${1:-gpu-operator}

if [ -z "$NAMESPACE" ]; then
  echo "Error: Please specify a namespace."
  exit 3
fi

# Get the current timestamp
CURRENT_TIME=$(date +%s)

# Fetch pending pods and their timestamps in the specified namespace
PENDING_PODS=$(kubectl get pods -n "$NAMESPACE" --field-selector=status.phase=Pending -o=json)

# Parse the pod creation timestamps and calculate their age in seconds
PENDING_AGE=$(echo "$PENDING_PODS" | jq -r '.items[] | select(.status.startTime != null) | .status.startTime' | while read start_time; do
  # Convert start_time to timestamp and calculate age
  POD_AGE=$(date -d "$start_time" +%s)
  AGE_DIFF=$((CURRENT_TIME - POD_AGE))
  echo "$AGE_DIFF"
done)

# Count the number of pending pods within the specified timeframes
COUNT_3MIN=$(echo "$PENDING_AGE" | awk -v time_limit=180 '$1 <= time_limit' | wc -l)
COUNT_5MIN=$(echo "$PENDING_AGE" | awk -v time_limit=300 '$1 <= time_limit' | wc -l)

# Set conditions for warning and critical
if [ "$COUNT_3MIN" -ge 2 ] && [ "$COUNT_5MIN" -lt 5 ]; then
  echo "WARNING: There are $COUNT_3MIN pending pods in the last 3 minutes."
  exit 1
elif [ "$COUNT_5MIN" -ge 5 ]; then
  echo "CRITICAL: There are $COUNT_5MIN pending pods in the last 5 minutes."
  exit 2
else
  echo "OK: No pending pods in the last 3-5 minutes."
  exit 0
fi

