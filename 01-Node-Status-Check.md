# 1. Node Status Check

## Command with Query

```bash
kubectl get nodes -o json | jq -r '.items[] | "\(.metadata.name): Ready=\(.status.conditions[] | select(.type=="Ready") | .status), MemoryPressure=\(.status.conditions[] | select(.type=="MemoryPressure") | .status), DiskPressure=\(.status.conditions[] | select(.type=="DiskPressure") | .status), NetworkUnavailable=\(.status.conditions[] | select(.type=="NetworkUnavailable") | .status), Cordoned=\(.spec.unschedulable // false)"'
```

Alternative (detailed view):
```bash
kubectl get node <node-name> -o json | jq '.status.conditions'
```

## Expected Output

**Healthy output:**
```
vmi3565261: Ready=True, MemoryPressure=False, DiskPressure=False, NetworkUnavailable=False, Cordoned=false
vmi3565262: Ready=True, MemoryPressure=False, DiskPressure=False, NetworkUnavailable=False, Cordoned=false
vmi3577894: Ready=True, MemoryPressure=False, DiskPressure=False, NetworkUnavailable=False, Cordoned=false
```

**Problem output (node NotReady):**
```
vmi3565261: Ready=True, MemoryPressure=False, DiskPressure=False, NetworkUnavailable=False, Cordoned=false
vmi3565262: Ready=False, MemoryPressure=False, DiskPressure=False, NetworkUnavailable=False, Cordoned=false
vmi3577894: Ready=True, MemoryPressure=False, DiskPressure=False, NetworkUnavailable=False, Cordoned=false
```

**Problem output (node has memory pressure):**
```
vmi3565262: Ready=True, MemoryPressure=True, DiskPressure=False, NetworkUnavailable=False, Cordoned=false
```

**Problem output (node cordoned):**
```
vmi3565262: Ready=True, MemoryPressure=False, DiskPressure=False, NetworkUnavailable=False, Cordoned=true
```

## Risk

If NOT monitored, the following risks are undetected:

- **Node goes NotReady** (kubelet crash, network partition, kernel panic) → nothing alerts until 5+ minutes of pod failures
- **Node hits MemoryPressure** → pods start getting evicted silently, training jobs fail without clear cause
- **Node hits DiskPressure** → image garbage collection fails, new pods can't start, containers wedged
- **NetworkUnavailable** → node network misconfigured after CNI plugin crash, nothing reaches that node
- **Node cordoned** during maintenance but never uncordoned → 25% of cluster capacity silently lost

## Gap Covered

### Gap 1.1: No Kubernetes Node Condition Check

**Current situation:**
- Only pod-level checks exist (check-pod-status.sh, check-pod-pending.sh, check-pod-restarts.sh)
- No script checks node Ready condition, pressure states, or cordon status
- When node goes NotReady, it takes 5-10 minutes before pod checks fire (pod-eviction timeout)
- **Yesterday's incident:** node vmi3565262 went NotReady and was not detected until workloads started failing

**What this fills:**
- Direct detection of node Ready status (within seconds, not 5-10 minutes)
- Early warning on memory/disk/network issues BEFORE pods are affected
- Alerts on cordoned nodes that need uncordoning
- Clear "node is broken" vs "pod is broken" diagnosis
- **Priority: P1** (directly tied to yesterday's incident)
