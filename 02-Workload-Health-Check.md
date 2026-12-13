# 2. Workload Health Check (Deployment/StatefulSet/DaemonSet)

## Command with Query

```bash
kubectl get deployment,statefulset,daemonset -n <namespace> -o json | jq -r '.items[] | "\(.kind) \(.metadata.name): Desired=\(.spec.replicas // .status.desiredNumberScheduled), Ready=\(.status.readyReplicas // .status.numberReady), Available=\(.status.availableReplicas // "N/A")"'
```

**Can be customized to specific namespace:**
```bash
# Monitor gpu-operator namespace
kubectl get deployment,statefulset,daemonset -n gpu-operator -o json | jq -r '.items[] | "\(.kind) \(.metadata.name): Desired=\(.spec.replicas // .status.desiredNumberScheduled), Ready=\(.status.readyReplicas // .status.numberReady), Available=\(.status.availableReplicas // "N/A")"'

# Monitor all namespaces
kubectl get deployment,statefulset,daemonset --all-namespaces -o json | jq -r '.items[] | "\(.metadata.namespace) \(.kind) \(.metadata.name): Desired=\(.spec.replicas // .status.desiredNumberScheduled), Ready=\(.status.readyReplicas // .status.numberReady)"'
```

Alternative (human-readable table):
```bash
kubectl get deployment,statefulset,daemonset -n gpu-operator
```

Specific check for single workload:
```bash
kubectl get deployment <name> -n gpu-operator -o jsonpath='{.spec.replicas},{.status.readyReplicas},{.status.availableReplicas}'
```

## Expected Output

**Healthy output (all replicas ready):**
```
deployment gpu-operator: Desired=1, Ready=1, Available=1
deployment kwok-gpu-device-plugin: Desired=1, Ready=1, Available=1
deployment status-updater: Desired=1, Ready=1, Available=1
daemonset device-plugin: Desired=2, Ready=2, Available=2
daemonset nvidia-dcgm-exporter: Desired=2, Ready=2, Available=2
```

**Problem output (Deployment has 0 replicas):**
```
deployment gpu-operator: Desired=1, Ready=0, Available=0
deployment nvidia-dcgm-exporter: Desired=1, Ready=0, Available=0
daemonset device-plugin: Desired=2, Ready=2, Available=2
```

**Problem output (Partial rollout - only some replicas ready):**
```
deployment status-updater: Desired=3, Ready=2, Available=2
daemonset device-plugin: Desired=8, Ready=6, Available=6
```

**Problem output (DaemonSet missing on specific nodes):**
```
daemonset nvidia-dcgm-exporter: Desired=8, Ready=6, Available=6
# (2 nodes missing the GPU metrics collector)

# To find WHICH nodes are missing the pod:
kubectl get pods -n gpu-operator -o wide -l app=nvidia-dcgm-exporter
# Output shows pods only on nodes: node-1, node-2, node-3, node-4, node-5, node-6
# Missing from: node-7, node-8

# This means:
# - GPU metrics not collected from node-7 and node-8
# - GPU health, temperature, Xid errors invisible on those 2 nodes
# - Training jobs on those nodes have no GPU monitoring
# - If GPU fails on node-7, it won't be detected until workload fails
```

## Risk

If NOT monitored, the following risks are undetected:

- **Deployment stuck at 0 replicas** → Critical workload (GPU operator, device-plugin) completely offline, no GPUs available to cluster
- **Partial rollout** → Update to 5 replicas, only 2 came up → 60% capacity lost but nothing alerts on it
- **DaemonSet missing on specific node** → Device-plugin pod missing on node-5 → all GPUs on node-5 become unschedulable, invisible until training job tries to run there
- **GPU monitoring blind spot** → DCGM exporter missing on 2 nodes → GPU temperatures, ECC errors, Xid faults not detected on those nodes until workload fails
- **Workload silently failing** → Desired=5, Ready=2 for hours → training workloads keep hitting scheduling failures with no "workload health" alert
- **Cascading failures** → If device-plugin is down on 2/8 nodes, those 2 nodes can't schedule any GPU pods, but only pod-level checks exist (no workload view)

## Gap Covered

### Gap 1.5: No Workload-Level Health Check

**Current situation:**
- Only pod-level checks (check-pod-status.sh) look at individual pods
- Pod check says "OK: 2 running pods" but doesn't know if that's 2 of 5 desired (60% failure)
- Deployment/StatefulSet/DaemonSet rollout status is completely invisible
- A Deployment wanting 5 replicas but only achieving 2 is not detected

**What this fills:**
- Compare desired replicas with actual ready replicas
- Detect partial failures in workload rollouts
- Catch DaemonSet coverage gaps (desired 8 nodes, only 6 running the pod)
- Alert on "incomplete workload" vs just "some pods exist"
- **Priority: P2** (affects critical GPU operator components)
