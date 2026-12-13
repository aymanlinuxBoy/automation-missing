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
```bash
$ kubectl get deployment,statefulset,daemonset -n gpu-operator
NAME                                        READY   UP-TO-DATE   AVAILABLE   AGE
deployment.apps/gpu-operator                1/1     1            1           40d
deployment.apps/status-updater              1/1     1            1           40d
deployment.apps/topology-server             1/1     1            1           40d

NAME                                  DESIRED   CURRENT   READY   UP-TO-DATE   AVAILABLE   AGE
daemonset.apps/device-plugin          2         2         2       2            2           40d
daemonset.apps/nvidia-dcgm-exporter   2         2         2       2            2           40d
```
✅ **Status:** All Desired = Ready = Available = Current

**Problem output (Deployment has 0 replicas - CRITICAL):**
```bash
$ kubectl get deployment,statefulset,daemonset -n gpu-operator
NAME                                        READY   UP-TO-DATE   AVAILABLE   AGE
deployment.apps/gpu-operator                0/1     0            0           40d
deployment.apps/nvidia-dcgm-exporter        0/1     0            0           40d
deployment.apps/status-updater              1/1     1            1           40d

NAME                                  DESIRED   CURRENT   READY   UP-TO-DATE   AVAILABLE   AGE
daemonset.apps/device-plugin          2         2         2       2            2           40d
```
❌ **Status:** gpu-operator READY=0/1, Available=0 → GPU operator is DOWN, no GPUs available to cluster

**Problem output (Partial rollout - only some replicas ready - WARNING):**
```bash
$ kubectl get deployment,statefulset,daemonset -n gpu-operator
NAME                                        READY   UP-TO-DATE   AVAILABLE   AGE
deployment.apps/status-updater              2/3     2            2           40d

NAME                                  DESIRED   CURRENT   READY   UP-TO-DATE   AVAILABLE   AGE
daemonset.apps/device-plugin          8         6         6       6            6           40d
```
⚠️ **Status:** status-updater READY=2/3 (1 replica missing), device-plugin READY=6/8 (2 nodes missing)

**Problem output (DaemonSet missing on specific nodes):**
```bash
$ kubectl get daemonset nvidia-dcgm-exporter -n gpu-operator -o wide
NAME                   DESIRED   CURRENT   READY   UP-TO-DATE   AVAILABLE   CONTAINERS             AGE
nvidia-dcgm-exporter   8         6         6       6            6           nvidia-dcgm-exporter   40d

# To find WHICH nodes are missing the pod:
$ kubectl get pods -n gpu-operator -o wide -l app=nvidia-dcgm-exporter
NAME                             READY   STATUS    RESTARTS   AGE   IP           NODE
nvidia-dcgm-exporter-node1       1/1     Running   0          40d   10.0.0.10    node-1
nvidia-dcgm-exporter-node2       1/1     Running   0          40d   10.0.0.11    node-2
nvidia-dcgm-exporter-node3       1/1     Running   0          40d   10.0.0.12    node-3
nvidia-dcgm-exporter-node4       1/1     Running   0          40d   10.0.0.13    node-4
nvidia-dcgm-exporter-node5       1/1     Running   0          40d   10.0.0.14    node-5
nvidia-dcgm-exporter-node6       1/1     Running   0          40d   10.0.0.15    node-6
# Missing from: node-7, node-8
```
⚠️ **Status:** Only 6 of 8 nodes have the GPU metrics collector
- GPU metrics NOT collected from node-7 and node-8
- GPU health, temperature, Xid errors INVISIBLE on those 2 nodes
- Training jobs on those nodes have NO GPU monitoring
- If GPU fails on node-7, it won't be detected until workload fails

**Visual illustration:**
```
Cluster state: DaemonSet has 8 desired, only 6 ready

┌─────────────────────────────────────────────────────────────────┐
│                       8 GPU NODES IN CLUSTER                     │
├─────────────────────────────────────────────────────────────────┤
│                                                                   │
│  ✅ node-1: nvidia-dcgm-exporter RUNNING (Collecting metrics)    │
│  ✅ node-2: nvidia-dcgm-exporter RUNNING (Collecting metrics)    │
│  ✅ node-3: nvidia-dcgm-exporter RUNNING (Collecting metrics)    │
│  ✅ node-4: nvidia-dcgm-exporter RUNNING (Collecting metrics)    │
│  ✅ node-5: nvidia-dcgm-exporter RUNNING (Collecting metrics)    │
│  ✅ node-6: nvidia-dcgm-exporter RUNNING (Collecting metrics)    │
│                                                                   │
│  ❌ node-7: NO POD (GPU failures will NOT be detected!)          │
│  ❌ node-8: NO POD (GPU failures will NOT be detected!)          │
│                                                                   │
├─────────────────────────────────────────────────────────────────┤
│  DESIRED: 8  |  CURRENT: 6  |  READY: 6  |  AVAILABLE: 6        │
│                                                                   │
│  Problem: 2 nodes are BLIND to GPU issues                        │
│  Impact: Training jobs on node-7, node-8 have no GPU monitoring  │
└─────────────────────────────────────────────────────────────────┘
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
