#!/bin/bash

# check-node-status.sh
#
# Monitors Kubernetes node health: Ready condition, resource pressure
# conditions, and cordon/unschedulable state.
#
# Gap covered: Gap 1.1 (No Kubernetes node condition check)
# Risk mitigated: Nodes going NotReady/unresponsive without detection
#
# Exit codes:
#   0 = OK (all nodes Ready and schedulable)
#   1 = WARNING (some nodes have pressure conditions but are still Ready)
#   2 = CRITICAL (node is NotReady, NetworkUnavailable, or cordoned)
#   3 = UNKNOWN (can't reach API server or missing tools)

set -euo pipefail

export KUBECONFIG="${KUBECONFIG:-~/.kube/config}"

# Verify required tools
if ! command -v kubectl &> /dev/null; then
  echo "UNKNOWN: kubectl not found"
  exit 3
fi

if ! command -v jq &> /dev/null; then
  echo "UNKNOWN: jq not found"
  exit 3
fi

# Test API server reachability first
if ! timeout 10 kubectl cluster-info &>/dev/null; then
  echo "UNKNOWN: Cannot reach Kubernetes API server (timeout after 10s)"
  exit 3
fi

# Fetch all nodes with timeout
NODES_JSON=$(timeout 15 kubectl get nodes -o json 2>&1) || {
  echo "UNKNOWN: Unable to query nodes (API server unreachable or timed out after 15s)"
  exit 3
}

# Arrays for different severity levels
critical_msgs=()
warning_msgs=()
ok_count=0

# Process each node
while read -r node; do
  name=$(echo "$node" | jq -r '.metadata.name')
  unschedulable=$(echo "$node" | jq -r '.spec.unschedulable // false')

  # Extract conditions
  ready=$(echo "$node" | jq -r '.status.conditions[]? | select(.type=="Ready") | .status')
  mem_pressure=$(echo "$node" | jq -r '.status.conditions[]? | select(.type=="MemoryPressure") | .status')
  disk_pressure=$(echo "$node" | jq -r '.status.conditions[]? | select(.type=="DiskPressure") | .status')
  pid_pressure=$(echo "$node" | jq -r '.status.conditions[]? | select(.type=="PIDPressure") | .status')
  net_unavailable=$(echo "$node" | jq -r '.status.conditions[]? | select(.type=="NetworkUnavailable") | .status')

  # Build node status string
  node_status="$name: Ready=$ready, MemoryPressure=$mem_pressure, DiskPressure=$disk_pressure, PIDPressure=$pid_pressure, NetworkUnavailable=$net_unavailable, Cordoned=$unschedulable"

  # Critical checks (highest priority)
  if [[ "$ready" != "True" ]]; then
    critical_msgs+=("$name: Ready=${ready:-Unknown} (node is NOT ready for scheduling)")
  elif [[ "$net_unavailable" == "True" ]]; then
    critical_msgs+=("$name: NetworkUnavailable=True (node network misconfigured)")
  elif [[ "$unschedulable" == "true" ]]; then
    critical_msgs+=("$name: Cordoned/Unschedulable (no new pods can be scheduled)")
  elif [[ "$mem_pressure" == "True" ]] || [[ "$disk_pressure" == "True" ]] || [[ "$pid_pressure" == "True" ]]; then
    # Warning checks (medium priority)
    warning_msgs+=("$name: Pressure detected - Memory=$mem_pressure, Disk=$disk_pressure, PID=$pid_pressure")
  else
    # All OK
    ((ok_count++))
  fi

done < <(echo "$NODES_JSON" | jq -c '.items[]')

# Generate output and determine exit code
exit_code=0

if [ "${#critical_msgs[@]}" -gt 0 ]; then
  echo "CRITICAL: One or more nodes have critical issues:"
  printf '%s\n' "${critical_msgs[@]}"
  exit_code=2
elif [ "${#warning_msgs[@]}" -gt 0 ]; then
  echo "WARNING: One or more nodes have pressure conditions:"
  printf '%s\n' "${warning_msgs[@]}"
  exit_code=1
else
  echo "OK: All $ok_count nodes are Ready and schedulable"
  exit_code=0
fi

exit $exit_code
