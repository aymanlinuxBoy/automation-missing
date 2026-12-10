#!/bin/bash

export KUBECONFIG=kubeconfig.yaml

# Check if namespace argument is provided
if [[ -z "$1" ]]; then
    echo "CRITICAL: Namespace argument is required"
    exit 2
fi

namespace="$1"

# Check if the namespace exists
if ! kubectl get namespace "$namespace" &>/dev/null; then
    echo "CRITICAL: Namespace '$namespace' does not exist or you lack permissions"
    exit 2
fi

# Fetch pods in the specified namespace
pods=$(kubectl get pods -n "$namespace" -o json 2>/dev/null)

# Check if any pods are found
pod_count=$(echo "$pods" | jq -r '.items | length' 2>/dev/null)
if [[ -z "$pod_count" || "$pod_count" -eq 0 ]]; then
    echo "WARNING: Namespace '$namespace' exists but contains no pods"
    exit 1
fi

# Process pod statuses
critical_pods=()
while IFS=: read -r name status; do
    if [[ "$status" == "Pending" || "$status" == "Failed" ]]; then
        critical_pods+=("$name ($status)")
    fi
done <<< "$(echo "$pods" | jq -r '.items[] | "\(.metadata.name):\(.status.phase)"')"

# Generate output based on findings
if [[ ${#critical_pods[@]} -ne 0 ]]; then
    echo "CRITICAL: Pods in bad states in namespace $namespace:"
    printf '%s\n' "${critical_pods[@]}"
    exit 2
else
    echo "OK: All pods are running or completed in namespace $namespace"
    exit 0
fi

