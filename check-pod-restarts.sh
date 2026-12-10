#!/bin/bash

#  Set KUBECONFIG if not in default location
export KUBECONFIG=kubeconfig.yaml

# Configurable variables
NAMESPACE="${1:-default}"
WARNING_RESTARTS=2
WARNING_MINUTES=10
CRITICAL_RESTARTS=5
CRITICAL_MINUTES=5

# Get current timestamp
NOW=$(date +%s)

# Check if namespace exists
if ! kubectl get namespace "$NAMESPACE" &>/dev/null; then
    echo "CRITICAL: Namespace '$NAMESPACE' does not exist."
    exit 2
fi

# Get pod data (name, restartCount, lastFinished time) using jq
PODS_JSON=$(kubectl get pods -n "$NAMESPACE" -o json)

# Function to convert RFC3339 timestamp to epoch seconds
to_epoch() {
    date --date="$1" +%s 2>/dev/null
}

# Output buffers
CRITICAL_MSGS=""
WARNING_MSGS=""

# Loop over each pod + container
echo "$PODS_JSON" | jq -r '.items[] | .metadata.name as $pod | .status.containerStatuses[]? | 
  "\($pod) \(.restartCount) \(.lastState.terminated.finishedAt // "null")"' | while read -r pod restartCount finishedAt; do

    # Skip if no recent restart info
    if [[ "$finishedAt" == "null" ]]; then
        continue
    fi

    # Convert time to epoch
    FINISHED_EPOCH=$(to_epoch "$finishedAt")
    [[ -z "$FINISHED_EPOCH" ]] && continue

    AGE_MIN=$(( (NOW - FINISHED_EPOCH) / 60 ))

    # Evaluate CRITICAL
    if [[ "$restartCount" -ge "$CRITICAL_RESTARTS" && "$AGE_MIN" -le "$CRITICAL_MINUTES" ]]; then
        CRITICAL_MSGS+="CRITICAL: Pod $pod restarted $restartCount times, last ${AGE_MIN} min ago\n"
    elif [[ "$restartCount" -ge "$WARNING_RESTARTS" && "$AGE_MIN" -le "$WARNING_MINUTES" ]]; then
        WARNING_MSGS+="WARNING: Pod $pod restarted $restartCount times, last ${AGE_MIN} min ago\n"
    fi
done

# Output and exit
if [[ -n "$CRITICAL_MSGS" ]]; then
    echo -e "$CRITICAL_MSGS"
    exit 2
elif [[ -n "$WARNING_MSGS" ]]; then
    echo -e "$WARNING_MSGS"
    exit 1
else
    echo "OK: No pods exceeded restart thresholds in namespace '$NAMESPACE'."
    exit 0
fi


