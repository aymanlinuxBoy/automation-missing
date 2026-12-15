# Kubernetes GPU Cluster Monitoring - Complete Implementation Guide

## Executive Summary

**Objective:** Implement 7 critical monitoring checks to detect cluster failures early, preventing undetected outages, data loss, and performance degradation.

**Scope:** Kubernetes control plane, node infrastructure, and GPU health monitoring.

**Timeline:** Phased implementation over 4 weeks.

---

## Monitoring Checks Overview

| Check Name | What It Monitors | Business Impact if Not Applied |
|---|---|---|
| **Node Status Check** | Cluster node health: Ready status, Memory/Disk pressure, Network connectivity | Nodes go offline undetected. Pod evictions happen without warning. 25% cluster capacity may be lost silently. |
| **Workload Health Check** | GPU operator and critical services replica health and availability | GPU monitoring services fail without detection. Cluster loses visibility into 2+ nodes. Outages undetected until user reports issues. |
| **K8s Events Check** | Scheduling failures, pod unhealthy alerts, image pull errors, resource exhaustion | Incident diagnosis takes 30+ minutes instead of 5. Root causes unknown. Resolution delayed, SLA violations. |
| **API Server Health Check** | Kubernetes API server availability, response time, all components operational | Kubernetes control plane failure undetected. All cluster operations blocked. Automated workload management fails. Complete cluster outage. |
| **GPU Allocatable Check** | GPU capacity available to Kubernetes vs actual hardware. Device plugin status. | 50% of GPU capacity becomes unavailable without warning. Training jobs fail or run on broken GPUs. Data corruption risk. |
| **GPU PCIe Link Check** | GPU bandwidth allocation and performance. PCIe link speed and width. | GPU performance degrades 50-75% undetected. Training jobs run 2x slower. Users see "slow cluster" without understanding cause. |
| **Node Metrics Check** | Node resources: Disk space, CPU load, available memory, process limits | Nodes run out of storage or memory without warning. Services fail to start. Cascading failures across cluster. |

---

## Implementation Roadmap

### Phase 1: Planning & Preparation (Week 1)

**Step 1.1: Review & Approval**
- [ ] Review all 7 monitoring checks with operations team
- [ ] Identify which checks are highest priority (recommend: Node Status, API Server, GPU Allocatable)
- [ ] Get stakeholder approval for implementation timeline
- [ ] Assign check owners (who is responsible for each)

**Step 1.2: Infrastructure Assessment**
- [ ] Audit current monitoring stack (Prometheus, Grafana, Sensu, etc.)
- [ ] Identify where alerts will be sent (Teams, Slack, PagerDuty, email)
- [ ] Check SSH access to all nodes from monitoring system
- [ ] Verify kubectl access and credentials available to monitoring scripts
- [ ] Review alert thresholds and determine any customizations needed

**Step 1.3: Documentation & Training**
- [ ] Create runbooks for each check (what to do when alert fires)
- [ ] Document on-call procedures for each check type
- [ ] Train ops team on troubleshooting steps for each check
- [ ] Create dashboard mockups showing all check status

---

### Phase 2: Implementation - Critical Checks (Week 2-3)

**Step 2.1: Deploy Node Status Check (Gap 1.1) - PRIORITY 1**

**Command to run:**
```bash
kubectl get nodes -o json | jq -r '.items[] | "\(.metadata.name): Ready=\(.status.conditions[] | select(.type=="Ready") | .status)"'
```

**Alert triggers:**
- Any node Ready=False
- Any node with MemoryPressure=True
- Any node with DiskPressure=True
- Any node with NetworkUnavailable=True
- Any node with Cordoned=true

**Deployment steps:**
1. [ ] Add check to monitoring system (cron job every 60 seconds)
2. [ ] Configure alerts to on-call channel
3. [ ] Create runbook: "Node went NotReady"
4. [ ] Test alert firing by cordoning a node
5. [ ] Confirm team can acknowledge and resolve

---

**Step 2.2: Deploy API Server Health Check (Gap 1.8) - PRIORITY 1**

**Command to run:**
```bash
kubectl get --raw /healthz
kubectl get --raw /healthz/verbose
```

**Alert triggers:**
- Any timeout or connection error
- Latency > 5 seconds (warning)
- Latency > 10 seconds (critical)
- Any component failure in /healthz/verbose

**Deployment steps:**
1. [ ] Add check to monitoring system (cron job every 30 seconds)
2. [ ] Measure baseline latency on current cluster
3. [ ] Set alert thresholds based on baseline + 2x
4. [ ] Configure alerts to on-call channel
5. [ ] Create runbook: "API server slow/down"
6. [ ] Test by temporarily stopping API server pod

---

**Step 2.3: Deploy GPU Allocatable Check (Gap 1.3) - PRIORITY 1**

**Command to run:**
```bash
for node in $(kubectl get nodes -o jsonpath='{.items[*].metadata.name}'); do
  k8s_gpus=$(kubectl get node $node -o jsonpath='{.status.allocatable.nvidia\.com/gpu}')
  hardware_gpus=$(ssh $node nvidia-smi -L | wc -l)
  echo "Node: $node → K8s=$k8s_gpus, Hardware=$hardware_gpus"
done
```

**Alert triggers:**
- K8s GPU capacity < Hardware GPU count (device-plugin issue)
- K8s GPU capacity = 0 (device-plugin crashed)
- Mismatch between expected and actual (e.g., 2 GPUs expected, only 1 showing)

**Deployment steps:**
1. [ ] Configure SSH access from monitoring system to all nodes
2. [ ] Add check to monitoring system (cron job every 2 minutes)
3. [ ] Determine expected GPU count per node type
4. [ ] Configure alerts to on-call channel
5. [ ] Create runbook: "GPU capacity mismatch"
6. [ ] Test by stopping device-plugin pod

---

### Phase 3: Implementation - Standard Checks (Week 3-4)

**Step 3.1: Deploy Workload Health Check (Gap 1.5)**

**Command to run:**
```bash
kubectl get deployment,statefulset,daemonset -n gpu-operator -o json | \
  jq -r '.items[] | "\(.kind) \(.metadata.name): Desired=\(.spec.replicas // .status.desiredNumberScheduled), Ready=\(.status.readyReplicas // .status.numberReady)"'
```

**Alert triggers:**
- Deployment: Ready < Desired
- DaemonSet: Ready < Desired (missing on nodes)
- Any replica count = 0

**Deployment steps:**
1. [ ] Add check to monitoring system (cron job every 60 seconds)
2. [ ] Focus initially on gpu-operator namespace
3. [ ] Configure alerts for critical services only (device-plugin, dcgm-exporter)
4. [ ] Create runbook: "Workload replica mismatch"
5. [ ] Test by scaling down a deployment

---

**Step 3.2: Deploy K8s Events Check (Gap 1.4)**

**Command to run:**
```bash
kubectl get events -n gpu-operator --field-selector type=Warning --sort-by='.lastTimestamp'
```

**Alert triggers:**
- Any FailedScheduling event
- Any Unhealthy event
- Any BackOff event (repeated restart)
- Any Failed event

**Deployment steps:**
1. [ ] Add check to monitoring system (cron job every 60 seconds)
2. [ ] Parse events and extract root cause messages
3. [ ] Deduplicate repeated events
4. [ ] Configure alerts to include event message
5. [ ] Create runbook: "Event-based diagnosis"
6. [ ] Test by triggering FailedScheduling (patch resource limits)

---

**Step 3.3: Deploy GPU PCIe Link Check (Gap 1.13)**

**Command to run:**
```bash
for i in {0..7}; do
  nvidia-smi -q -i $i 2>/dev/null | grep -E "Link Width|Link Speed" | sed "s/^/GPU $i: /"
done
```

**Alert triggers:**
- Link Width < expected (e.g., x4 when should be x8)
- Link Width degradation detected
- Any throttle reason (Power, Thermal, Current)

**Deployment steps:**
1. [ ] Configure SSH access to GPU nodes
2. [ ] Add check to monitoring system (cron job every 5 minutes)
3. [ ] Determine expected link width per GPU count
4. [ ] Configure alerts to on-call channel
5. [ ] Create runbook: "GPU PCIe degradation"
6. [ ] Test by monitoring during heavy GPU load

---

**Step 3.4: Deploy Node Metrics Check (Gap 1.11)**

**Command to run:**
```bash
ssh <node-name> bash -c '
  disk_usage=$(df / | awk "NR==2 {print \$5}" | sed "s/%//")
  mem_usage=$(free | awk "NR==2 {printf \"%.0f\", \$3/\$2*100}")
  load=$(uptime | awk -F "load average:" "{print \$2}" | awk "{print \$1}")
  procs=$(ps aux | wc -l)
  echo "Disk: ${disk_usage}% | Memory: ${mem_usage}% | Load: ${load} | Processes: ${procs}"
'
```

**Alert triggers:**
- Disk usage > 85% (warning) or > 95% (critical)
- Memory usage > 90% (warning) or > 98% (critical)
- Load average > CPU count
- Process count > 500 (warning) or > 1000 (critical)

**Deployment steps:**
1. [ ] Configure SSH access to all nodes
2. [ ] Add check to monitoring system (cron job every 5 minutes)
3. [ ] Set alert thresholds based on node resources
4. [ ] Configure alerts to on-call channel
5. [ ] Create runbook: "Node resource exhaustion"
6. [ ] Test by filling disk or creating processes

---

### Phase 4: Validation & Handoff (Week 4)

**Step 4.1: Integration Testing**
- [ ] Run all checks simultaneously, verify no conflicts
- [ ] Verify alerts route correctly to on-call team
- [ ] Test alert escalation (after N minutes if not acknowledged)
- [ ] Verify check output is logged for audit trail

**Step 4.2: Runbook Review**
- [ ] Walk through each runbook with ops team
- [ ] Practice troubleshooting steps for each check
- [ ] Identify gaps or additional steps needed
- [ ] Document any cluster-specific variations

**Step 4.3: Dashboard Setup**
- [ ] Create monitoring dashboard showing all 7 checks
- [ ] Display latest check results
- [ ] Show historical trends
- [ ] Link to detailed check documentation

**Step 4.4: Handoff to Operations**
- [ ] Brief entire ops team on monitoring checks
- [ ] Assign on-call rotation and escalation procedures
- [ ] Document support contact for each check owner
- [ ] Schedule 2-week post-implementation review

---

## Success Criteria

### Immediate (Week 1-2)
- [ ] All Priority 1 checks (Node Status, API Server, GPU Allocatable) deployed and alerting
- [ ] Team trained and familiar with alerts
- [ ] Zero false positives from baseline checks

### Short-term (Week 3-4)
- [ ] All 7 checks deployed and alerting
- [ ] Runbooks completed and tested
- [ ] Dashboard showing all check status
- [ ] Ops team confident in troubleshooting

### Long-term (Month 2+)
- [ ] Mean time to detection (MTTD) < 5 minutes for critical issues
- [ ] Mean time to resolution (MTTR) improved by 50%
- [ ] Zero undetected outages attributed to monitoring gaps
- [ ] Cluster stability improved (fewer cascading failures)

---

## Detailed Check Documentation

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
# 3. K8s Events Check (Root Cause Analysis)

## Command with Query

**Get all events in a specific namespace (customizable):**
```bash
kubectl get events -n gpu-operator --sort-by='.lastTimestamp'
```

**Get events across all namespaces:**
```bash
kubectl get events --all-namespaces --sort-by='.lastTimestamp'
```

**Get only Warning-type events (problems):**
```bash
kubectl get events -n gpu-operator --field-selector type=Warning --sort-by='.lastTimestamp'
```

**Watch events in real-time:**
```bash
kubectl get events -n gpu-operator --watch
```

**Get detailed event information:**
```bash
kubectl describe events -n gpu-operator
# or
kubectl get events -n gpu-operator -o yaml
```

**Combined check - pod status + root cause events:**
```bash
# Step 1: Check pod status
kubectl get pods -n gpu-operator

# Step 2: If any are Pending/Failed, see WHY:
kubectl get events -n gpu-operator --field-selector involvedObject.name=<pod-name>
```

## Expected Output

**Healthy output (no Warning events):**
```bash
$ kubectl get events -n gpu-operator --field-selector type=Warning
No resources found in gpu-operator namespace.

✅ Status: No WARNING events detected
```

**Problem output #1 (FailedScheduling - insufficient resources):**
```bash
$ kubectl get events -n gpu-operator --sort-by='.lastTimestamp'
NAMESPACE      NAME                                   REASON              MESSAGE                                                              COUNT   AGE
gpu-operator   device-plugin-5s54t.17eb6a1a2b3c4d5e   FailedScheduling    0/8 nodes are available: 8 Insufficient memory                     3       2m15s
gpu-operator   device-plugin-5s54t.17eb6a1a2b3c4d5f   FailedScheduling    0/4 nodes are available: 2 node(s) had taints, 2 Insufficient GPU 5       1m30s
gpu-operator   dcgm-exporter-node2.17eb6a1a2b3c5a1b  FailedScheduling    0/1 nodes are available: 1 node(s) had insufficient GPU memory    1       45s

⚠️ Status: FailedScheduling events found
Root cause: Pods cannot be scheduled due to insufficient resources
Impact: GPU operator pods are PENDING, cluster has blind spots
```

**Problem output #2 (Unhealthy - liveness probe failed):**
```bash
$ kubectl get events -n gpu-operator
NAMESPACE      NAME                               REASON          MESSAGE                                      COUNT   AGE
gpu-operator   device-plugin-abc12.17eb6a1a2b3c  Unhealthy       Liveness probe failed: HTTP probe failed    12      5m10s
gpu-operator   device-plugin-abc12.17eb6a1a2b3d  BackOff         Back-off restarting failed container         18      4m55s
gpu-operator   device-plugin-abc12.17eb6a1a2b3e  Killing         Killing container with signal SIGTERM        3       4m40s

❌ Status: Container is CRASHING
Root cause: Liveness probe failures (device-plugin unhealthy)
Impact: Device-plugin keeps restarting, can't register GPUs
```

**Problem output #3 (Image pull failed):**
```bash
$ kubectl get events -n gpu-operator
NAMESPACE      NAME                               REASON              MESSAGE                                           COUNT   AGE
gpu-operator   dcgm-exporter-node1.17eb6a1a2b3c  Failed             Failed to pull image "docker.io/nvidia/dcgm-exporter:v3.2.4": image not found   2    3m
gpu-operator   dcgm-exporter-node1.17eb6a1a2b3d  BackOff            Back-off pulling image "docker.io/nvidia/dcgm-exporter:v3.2.4"                 5    2m40s

❌ Status: ImagePullBackOff
Root cause: Container image doesn't exist or not accessible
Impact: DCGM exporter can't start, GPU metrics collection offline
```

**Problem output #4 (Insufficient GPU memory / allocation issues):**
```bash
$ kubectl get events -n gpu-operator
NAMESPACE      NAME                               REASON              MESSAGE                                              COUNT   AGE
gpu-operator   gpu-job-123.17eb6a1a2b3c          OutOfMemory         Pod requested 16Gi GPU memory, only 8Gi available    1       10s
gpu-operator   gpu-job-123.17eb6a1a2b3d          FailedScheduling    0/8 nodes available: 8 Insufficient nvidia.com/gpu   8       8s

⚠️ Status: GPU allocation failure
Root cause: Pod requested more GPU than available
Impact: Job won't run, GPU capacity exhausted
```

**Problem output #5 (Node pressure / resource saturation):**
```bash
$ kubectl get events -n gpu-operator
NAMESPACE      NAME                               REASON              MESSAGE                                              COUNT   AGE
gpu-operator   device-plugin-node3.17eb6a1a2b3c  OutOfMemory         Node has insufficient memory available               1       15s
gpu-operator   device-plugin-node3.17eb6a1a2b3d  DiskPressure        Node has insufficient disk space available            1       10s
gpu-operator   device-plugin-node3.17eb6a1a2b3e  PIDPressure         Node has too many processes running                  1       5s

❌ Status: Node resource pressure detected
Root cause: Node running out of memory/disk/PIDs
Impact: GPU operator pods can't schedule, node may become NotReady
```

## Risk

If NOT monitored, the following risks are undetected:

- **FailedScheduling events hidden** → Pods are Pending, but you don't know why (insufficient memory vs insufficient GPU vs taints)
- **Image pull failures invisible** → Container can't start but pod status says "Pending" (doesn't show it's trying to pull image)
- **Liveness probe failures silent** → Pod restarts 50 times, but you only see "CrashLoopBackOff", not the actual probe failure reason
- **Device-plugin unhealthy** → Pod running but device-plugin liveness probe failing, GPUs not being registered
- **Node resource pressure not detected** → Node has insufficient memory/disk, but you're only looking at pod-level metrics
- **Early warning signs missed** → Events show problems 5-10 minutes before pod actually fails
- **Root cause diagnosis delayed** → Without events, you're debugging blind ("pod is pending" vs "pod is pending because of insufficient GPU memory")

## Understanding: Pod Status vs Events

**Pod Status tells you WHAT:**
```
Pod Status: Pending ❌
(That's it - pod is not running, but WHY?)
```

**Events tell you WHY:**
```
Event 1: FailedScheduling → "Insufficient memory on 8 nodes"
Event 2: BackOff → "Restarting after failure"
Event 3: Pulling → "Downloading container image..."

(Now you know exactly what's broken)
```

## Visual Illustration

```
SCENARIO: Device-plugin pod won't start

WITHOUT EVENTS MONITORING (Blind):
┌──────────────────────────────────────────┐
│          kubectl get pods                │
│                                          │
│ NAME                READY   STATUS       │
│ device-plugin-abc   0/1     Pending ❌  │
│                                          │
│ Questions:                               │
│ ├─ Why is it Pending? ❓                 │
│ ├─ Waiting for resources? ❓            │
│ ├─ Image pull issue? ❓                 │
│ └─ Stuck on scheduling? ❓              │
│                                          │
│ You're debugging BLIND                   │
└──────────────────────────────────────────┘

WITH EVENTS MONITORING (Clear):
┌──────────────────────────────────────────┐
│          kubectl get events              │
│                                          │
│ REASON: FailedScheduling                 │
│ MESSAGE: "0/8 nodes available:           │
│          8 Insufficient GPU memory"      │
│                                          │
│ REASON: Pulling                          │
│ MESSAGE: "Pulling image                  │
│          nvidia/device-plugin:v0.14.0"  │
│                                          │
│ REASON: Unhealthy                        │
│ MESSAGE: "Liveness probe failed:         │
│          socket: connection refused"     │
│                                          │
│ You know EXACTLY what's wrong ✅         │
│ Root cause: Device-plugin socket dead    │
│ Root cause: Insufficient GPU memory      │
│ Root cause: Image pull in progress       │
└──────────────────────────────────────────┘

TIMELINE WITH EVENTS:
Time 0:00 → Event: Pulling (image download starting)
Time 0:15 → Event: Pulled (image download complete)
Time 0:16 → Event: Created (container created)
Time 0:17 → Event: Started (container started)
Time 0:18 → Event: Unhealthy (liveness probe failed) ⚠️
Time 0:19 → Event: BackOff (restart in progress)
Time 0:35 → Event: Unhealthy (liveness probe failed) ⚠️
Time 0:36 → Event: BackOff (restart in progress)
Time 0:52 → Event: Unhealthy (liveness probe failed) ⚠️

WITHOUT EVENTS: "Pod is CrashLoopBackOff" ❌
WITH EVENTS: "Device-plugin liveness probe failing every 16s" ✅
            "Probe checking socket connectivity"
            "Socket not responding - plugin is broken"
```

## Gap Covered

### Gap 1.4: No K8s Events Monitoring for Root Cause Detection

**Current situation:**
- Operators see pod status (Pending, Running, Failed) but not WHY
- Root cause diagnosis requires manual investigation
- Early warning signs (image pull delays, probe failures) are missed
- Events scroll off screen without being captured
- No correlation between events and pod behavior over time

**What this fills:**
- Real-time monitoring of K8s events (FailedScheduling, Unhealthy, BackOff, Pulling, etc.)
- Root cause captured automatically (insufficient memory, probe failed, image missing)
- Customizable by namespace (-n gpu-operator or --all-namespaces)
- Warning-type events filter to focus on problems
- Early detection: events appear 5-10 minutes before pod failures manifest
- **Priority: P1** (critical for fast root-cause diagnosis during incidents)

**How operators use this:**

1. **Pod pending?** → Check events: Why is it pending?
2. **Pod crashing?** → Check events: Why is it crashing?
3. **Device-plugin down?** → Check events: Liveness probe failures? Socket errors?
4. **GPU capacity lost?** → Check events: FailedScheduling? Node pressure?

**Example incident response:**
```
User reports: "GPU jobs won't run"
Step 1: Check pod status → "device-plugin Pending"
Step 2: Check events → "FailedScheduling: 0/8 nodes available: 8 Insufficient GPU memory"
Step 3: Root cause found in 10 seconds ✅
Step 4: Action: Check node GPU capacity, restart device-plugin
```

Without this check → 30+ minutes of debugging
With this check → 2 minutes to identify and fix
# 5. API Server Health Check (Connectivity & Responsiveness)

## Command with Query

**Simple API server health check:**
```bash
kubectl get --raw /healthz
# Returns "ok" if API server healthy, error if not
```

**Check API server latency:**
```bash
time kubectl get nodes -o json | jq '.items | length'
# Measures round-trip latency (should be <1 second)
```

**Get detailed component status:**
```bash
kubectl get --raw /healthz/verbose
# Shows which components are failing (etcd, scheduler, etc.)
```

**Practical health check script:**
```bash
#!/bin/bash
# API Server Health Check

echo "1. Testing API server reachability..."
if timeout 5 kubectl cluster-info &>/dev/null; then
  echo "✅ API server reachable"
else
  echo "❌ API server unreachable (timeout)"
  exit 1
fi

echo "2. Testing basic API operation..."
if timeout 5 kubectl get nodes --no-headers &>/dev/null; then
  echo "✅ API server responding to queries"
else
  echo "❌ API server not responding to queries"
  exit 1
fi

echo "3. Checking API server health endpoint..."
if kubectl get --raw /healthz 2>/dev/null | grep -q "ok"; then
  echo "✅ API server health: OK"
else
  echo "❌ API server health: FAILED"
  exit 1
fi

echo "4. Measuring query latency..."
start=$(date +%s%N)
kubectl get nodes -o json > /dev/null
end=$(date +%s%N)
latency_ms=$(( (end - start) / 1000000 ))
echo "Query latency: ${latency_ms}ms"
if [ $latency_ms -gt 5000 ]; then
  echo "⚠️ WARNING: API server slow (>5s)"
  exit 2
fi

exit 0
```

## Expected Output

**Healthy output:**
```bash
$ kubectl get --raw /healthz
ok

$ time kubectl get nodes -o json | jq '.items | length'
3
real    0m0.456s

✅ Status: API server HEALTHY (latency <1s, components OK)
```

**Problem output #1 (API server unreachable):**
```bash
$ kubectl get --raw /healthz
error: Unable to connect to the server: dial tcp 10.0.0.1:6443: i/o timeout

❌ Status: API SERVER DOWN
- Impact: All kubectl commands fail, pods can't schedule, monitoring blind
```

**Problem output #2 (API server slow):**
```bash
$ time kubectl get nodes -o json | jq '.items | length'
3
real    0m12.342s

⚠️ Status: API SERVER SLOW (latency 12s, should be <1s)
- Root cause: Overloaded, etcd lagging, or network congestion
- Impact: Pod scheduling delayed, pod evictions delayed
```

**Problem output #3 (Component failure):**
```bash
$ kubectl get --raw /healthz/verbose
etcd ok
scheduler failed: reason unknown
kubecontroller ok
[-]server is unhealthy: failed=1

⚠️ Status: PARTIAL FAILURE (scheduler down, but API responding)
- Impact: Pods won't schedule, but queries still work
```

## Risk

If NOT monitored:

- **API server down** → All cluster operations fail (pod scheduling, device-plugin registration, monitoring queries)
- **API server slow** → Pods take 10+ seconds to schedule (should be <1s), root cause unknown
- **Component failures invisible** → Scheduler down but API responding → pods won't schedule, no alert
- **Cascading failures** → API server down → device-plugin can't register → GPU capacity shows 0 → monitoring blind

## Visual Illustration

```
HEALTHY:                       DOWN:                    SLOW:                  PARTIAL FAIL:
API Server ✅ <1s            API Server ❌ Timeout     API Server ✅ 12s      API Server ✅
  ↓                            ↓                         ↓                       Scheduler ❌
etcd ✅                       (all ops fail)           etcd ⚠️ lagging        (pods won't
  ↓                                                      ↓                       schedule)
Pods schedule ✅             Monitoring BLIND ❌      Slow scheduling ⚠️      
Device-plugin ✅             Device-plugin fails ❌   
                             GPU capacity = 0 ❌
```

## Understanding: Why API Server Matters

**API Server is the foundation:**
- Device-plugin → Registers GPU capacity
- Kubelet → Reports node status
- Scheduler → Assigns pods to nodes
- Controllers → Manage cluster resources

**When API Server fails:**
```
API down → Device-plugin can't register → GPU capacity shows 0
        → Scheduler can't assign pods → All new pods stuck Pending
        → Monitoring can't query → Cluster goes blind
```

## Gap Covered

### Gap 1.8: No API Server Health Monitoring

**Current situation:**
- API server down or slow, but no dedicated check
- Unclear if problem is API server, etcd, network, or auth
- Manual diagnosis required (try commands, check logs)
- Partial component failures invisible (scheduler down, API still responding)

**What this fills:**
- Reachability: Can you reach API server?
- Latency: How fast is it? (<1s normal, >5s warning, >10s critical)
- Component health: Which parts are failing? (etcd, scheduler, controller)
- Root cause: Distinguish between down/slow/partial-failure/auth-error

**Alert triggers:**
- Latency > 5 seconds (warning - overloaded)
- Latency > 10 seconds (critical - etcd/network issue)
- Timeout error (critical - API server down)
- Component failures (warning - scheduler/controller down)

**Priority: P1** (API server is foundation - everything else depends on it)

**Example:**
```
Symptom: "Pods won't schedule"
  
Without check: Debug scheduler, etcd, network blindly (30+ min)
With check: See latency=15s → Check etcd → Found: Disk I/O high (5 min) ✅
```
# 6. GPU Allocatable Check (K8s vs Hardware)

## Command with Query

**Kubernetes side (what K8s thinks is available):**
```bash
kubectl get node <node-name> -o jsonpath='{.status.allocatable.nvidia\.com/gpu}'
```

**Node hardware side (what actually exists):**
```bash
ssh <node-name> nvidia-smi -L | wc -l
```

**Compare both for each node:**
```bash
# Script to check all nodes
for node in $(kubectl get nodes -o jsonpath='{.items[*].metadata.name}'); do
  k8s_gpus=$(kubectl get node $node -o jsonpath='{.status.allocatable.nvidia\.com/gpu}')
  echo "Node: $node → K8s capacity: $k8s_gpus GPUs"
done

# Then SSH to each node and run:
nvidia-smi -L | wc -l
# Compare the numbers
```

## Expected Output

**Healthy output (K8s and hardware match):**
```bash
$ kubectl get node vmi3565262 -o jsonpath='{.status.allocatable.nvidia\.com/gpu}'
8

$ ssh vmi3565262 nvidia-smi -L | wc -l
8

✅ Status: K8s=8, Hardware=8 → MATCH (all 8 GPUs reported correctly)
```

**Problem output #1 (K8s over-reports, hardware has fewer):**
```bash
$ kubectl get node vmi3565262 -o jsonpath='{.status.allocatable.nvidia\.com/gpu}'
8

$ ssh vmi3565262 nvidia-smi -L | wc -l
7

❌ Status: K8s=8, Hardware=7 → MISMATCH
# Scheduler thinks 8 GPUs available, but only 7 work
# 8th GPU is broken or fallen off bus (Xid 79)
# A pod requesting 8 GPUs gets 1 non-working GPU
```

**Problem output #2 (K8s under-reports, device-plugin crashed):**
```bash
$ kubectl get node vmi3565262 -o jsonpath='{.status.allocatable.nvidia\.com/gpu}'
4

$ ssh vmi3565262 nvidia-smi -L | wc -l
8

⚠️ Status: K8s=4, Hardware=8 → MISMATCH
# Device plugin crashed or partial discovery
# Scheduler only sees 4 GPUs, 4 GPUs are invisible
# Cluster capacity is silently halved
```

**Problem output #3 (K8s sees nothing):**
```bash
$ kubectl get node vmi3565262 -o jsonpath='{.status.allocatable.nvidia\.com/gpu}'
0

$ ssh vmi3565262 nvidia-smi -L | wc -l
8

❌ CRITICAL: K8s=0, Hardware=8 → TOTAL MISMATCH
# Device plugin not running or failed to initialize
# Node advertises 0 GPUs to scheduler
# All 8 GPUs on this node are unschedulable
# 25% of cluster capacity lost (if 4-node cluster)
```

## Risk

If NOT monitored, the following risks are undetected:

- **GPU over-report (K8s > hardware)** → Scheduler places job requesting 8 GPUs, pod gets 1 broken GPU, training crashes or silently produces wrong results
- **Device-plugin under-reporting** → K8s thinks 4 GPUs available, hardware has 8 → 50% cluster capacity is invisible to scheduler
- **Device-plugin crash** → K8s shows 0 GPUs available, but 8 are on the hardware → entire node's GPU capacity lost, invisible until workload tries to schedule
- **GPU falls off bus (Xid 79)** → Hardware now has 7 GPUs, but K8s still advertises 8 → scheduler places job on the 8th slot which doesn't exist
- **Partial recovery** → After device-plugin restart, it re-discovers only 6 of 8 GPUs (due to bus issue), but K8s cache still shows 8 → split-brain persists until next kubelet restart

## Understanding Split-Brain Scenarios

**Split-brain** means K8s (Scheduler) and the Node (Hardware) **disagree on reality**:

### Scenario #1: Device-Plugin Crashed

**Timeline:**
1. Device-plugin running → Reports "8 GPUs available" → K8s caches it ✅
2. Device-plugin CRASHES → Stops updating K8s ❌
3. Hardware still has 8 GPUs ✅
4. K8s doesn't know plugin crashed → Uses cached value ⚠️

**Two different "truths":**
- Scheduler believes: "8 GPUs available" → Places pod for GPU training ✅
- Device-plugin: Not running → Can't allocate or manage GPUs ❌
- Hardware: 8 GPUs physically present → Completely idle ❌

**What happens when user submits a GPU job:**
```bash
$ kubectl apply -f gpu-training-job.yaml
# Job requires: 1 GPU

✅ Scheduler says: "Sure! Node has 8 GPUs, I'll place it here"
❌ Pod starts, but device-plugin is dead...
❌ CUDA initialization fails → Container crashes

$ kubectl logs gpu-training-job-abc123
CUDA Error: CUDA_VISIBLE_DEVICES not set
Error: Device plugin unavailable
ContainerStatus: CrashLoopBackOff (pod restarts 5, 10, 15 times)
```

**User sees:** "Cluster out of GPU capacity" (even though 8 GPUs are idle!)

---

### Scenario #2: GPU Hardware Failed (Xid 79)

**Timeline:**
1. All 8 GPUs working → K8s advertises 8 → Scheduler knows about 8 ✅
2. GPU 8 falls off PCIe bus (electrical failure, Xid 79 error) ❌
3. Only 7 GPUs left on hardware ⚠️
4. K8s cache NOT updated → Still thinks 8 are available ⚠️

**Two different "truths":**
- Scheduler believes: "8 GPUs available" ✅ (but 1 is dead)
- Hardware has: Only 7 GPUs ✅
- GPU 8: Physically failed ❌

**What happens when user submits a job requesting 8 GPUs:**
```bash
$ kubectl apply -f multi-gpu-training.yaml
# Job requires: 8 GPUs (needs all of them)

✅ Scheduler says: "Yes, all 8 GPUs available, pod scheduled"
❌ Pod gets allocated GPU 8 (the broken one)
❌ CUDA can't initialize on GPU 8 → Training fails
   OR SILENT DATA CORRUPTION (worst case!)

$ nvidia-smi on the node:
GPU 0: OK ✅
GPU 1: OK ✅
GPU 2: OK ✅
GPU 3: OK ✅
GPU 4: OK ✅
GPU 5: OK ✅
GPU 6: OK ✅
GPU 7: Xid 79 error (not responding) ❌
```

**User sees:** Training crashes OR produces wrong results (silent failure)

---

## Visual Illustration

```
HEALTHY STATE:
┌─────────────────────────────────────────┐
│          Kubernetes (Scheduler)         │
│  Allocatable GPU capacity: 8 GPUs ✅    │
└────────────────────┬────────────────────┘
                     │ (device-plugin)
                     │ (registered capacity)
┌────────────────────▼────────────────────┐
│          Node Hardware                  │
│  nvidia-smi -L → 8 GPUs ✅              │
└─────────────────────────────────────────┘
      ✅ Both agree → Pods work correctly


SPLIT-BRAIN #1 (Device-Plugin Crashed):
┌─────────────────────────────────────────┐
│          Kubernetes (Scheduler)         │
│  Allocatable GPU capacity: 8 GPUs       │
│  (cached, NOT UPDATED since plugin crash)
└────────────────────┬────────────────────┘
                     │ DISCONNECT! ❌
                     │ (device-plugin crashed)
┌────────────────────▼────────────────────┐
│          Node Hardware                  │
│  nvidia-smi -L → 8 GPUs ✅ (working!)   │
│  But K8s has NO WAY to allocate them    │
└─────────────────────────────────────────┘

RESULT OF SPLIT-BRAIN #1:
├─ Scheduler sees: 8 GPUs (outdated cached info)
├─ Plugin status: DOWN (can't allocate)
├─ Hardware has: 8 GPUs (idle, unreachable)
├─ Pod placed on node: Yes ✅
├─ Pod can use GPU: No ❌
└─ User sees: "CrashLoopBackOff" - pod keeps crashing


SPLIT-BRAIN #2 (GPU Hardware Failed):
┌─────────────────────────────────────────┐
│          Kubernetes (Scheduler)         │
│  Allocatable GPU capacity: 8 GPUs       │
│  (doesn't know GPU 8 fell off bus)      │
└────────────────────┬────────────────────┘
                     │
┌────────────────────▼────────────────────┐
│          Node Hardware                  │
│  nvidia-smi -L → 7 GPUs ✅ (1 missing)  │
│  GPU 8 → Xid 79 error (fell off PCIe)   │
└─────────────────────────────────────────┘

RESULT OF SPLIT-BRAIN #2:
├─ Scheduler sees: 8 GPUs (1 is dead)
├─ Pod allocated: GPU 8 (the broken one) ❌
├─ CUDA init: Fails OR silent data corruption
└─ User sees: "Training crash" or "wrong results"
```

## K8s-Side Diagnostic Guide (Why K8s Sees Only 4 GPUs)

### Common K8s-Side Causes

If K8s shows `4` but hardware has `8`, here are the K8s-layer reasons:

1. **Device-Plugin ListAndWatch Stream Broke**
   - Plugin sends GPUs 0-3 ✅, then socket connection dies ❌
   - Kubelet never receives GPUs 4-7
   - K8s caches partial list (4 only)

2. **Device-Plugin Pod Restarted Mid-Discovery**
   - Pod reports initial 4 GPUs to Kubelet ✅
   - Pod gets OOMKilled before discovering remaining 4 ❌
   - K8s registers only what was reported before crash

3. **Kubelet Restart with Stale Plugin State**
   - Device-plugin had reported 8 GPUs previously
   - Device-plugin crashes, restarts with broken discovery (4 GPUs only)
   - Kubelet restarts → reconnects to plugin → gets new state (4 only)

4. **Device-Plugin Health Check Filters 4 Out**
   - Plugin discovers 8 GPUs
   - Health check marks 4 as "unhealthy"
   - Plugin registers only 4 to K8s

5. **Socket Timeout / Incomplete Communication**
   - Kubelet calls plugin's ListAndWatch()
   - Receives initial 4 devices ✅
   - Stream hangs on sending remaining 4 ❌
   - Kubelet timeout → registers only 4

---

### How to Diagnose (K8s Layer Only)

**Step 1: Confirm K8s is seeing only 4**
```bash
$ kubectl get node <node-name> -o jsonpath='{.status.allocatable.nvidia\.com/gpu}'
4

$ kubectl describe node <node-name> | grep -A5 "Allocatable:"
Allocatable:
  nvidia.com/gpu: 4
```

**Step 2: Check device-plugin pod status**
```bash
$ kubectl get pods -n gpu-operator | grep device-plugin
nvidia-device-plugin-abc123          0/1     CrashLoopBackOff    12
# High restart count = pod crashing during discovery

$ kubectl get pod nvidia-device-plugin-abc123 -n gpu-operator -o jsonpath='{.status.containerStatuses[0].lastState}'
# Check: OOMKilled, Exit Code, Reason
```

**Step 3: Check device-plugin logs for K8s registration**
```bash
$ kubectl logs nvidia-device-plugin-abc123 -n gpu-operator | tail -30
# Look for messages like:
# "Registering devices: GPU 0, GPU 1, GPU 2, GPU 3"
# "Starting ListAndWatch stream"
# "ERROR: failed to send device update"
# "Connection reset by peer"
```

**Step 4: Check kubelet logs on the node**
```bash
$ ssh <node-name>
$ sudo journalctl -u kubelet -n 200 | grep -i "device-plugin\|nvidia\|allocatable"

# Look for:
# "device plugin socket timeout"
# "connection reset by peer"
# "failed to read from plugin"
# "incomplete device list received"
```

**Step 5: Check if device-plugin socket exists and is accessible**
```bash
$ ssh <node-name>
$ ls -la /var/lib/kubelet/device-plugins/nvidia.sock
# Should exist and be readable by kubelet

$ sudo netstat -an | grep nvidia
# Should show socket in LISTEN state
```

**Step 6: Check for resource limits on device-plugin pod**
```bash
$ kubectl describe pod nvidia-device-plugin-abc123 -n gpu-operator
Containers:
  device-plugin:
    Requests:
      memory:  256Mi    # ← May be too low
      cpu:     100m
    Limits:
      memory:  512Mi    # ← If pod uses more, it gets OOMKilled
      cpu:     500m

# If Requests/Limits too low, pod gets killed before finishing discovery
```

**Step 7: Check if device-plugin was recently restarted**
```bash
$ kubectl get pod nvidia-device-plugin-abc123 -n gpu-operator -o jsonpath='{.status.containerStatuses[0]}'
# Look at: startTime, restartCount, restartPolicy

# If RESTARTS > 5 in short time, something is crashing it
```

**Step 8: Look for socket communication errors**
```bash
$ kubectl logs nvidia-device-plugin-abc123 -n gpu-operator | grep -i "socket\|stream\|timeout\|error"

# Example bad patterns:
# "ERROR: ListAndWatch channel closed"
# "socket: permission denied"
# "connection refused"
# "stream broken"
```

---

### Quick Diagnostic Matrix

```
Symptom: K8s=4, Hardware=8

Is device-plugin pod RUNNING?
  ├─ YES → Go to: Check RESTARTS column
  │        HIGH restarts? 
  │        ├─ YES → Pod keeps crashing (OOMKilled/segfault)
  │        │        Action: Check limits, increase memory
  │        └─ NO → Check kubelet logs for socket errors
  │
  └─ NO → Pod not running
           Is it CrashLoopBackOff?
           ├─ YES → Check logs for why it crashed
           └─ NO → Pod evicted/deleted
                   Action: Check events, redeploy plugin

Do kubelet logs show socket errors?
  ├─ YES → Device-plugin socket communication broken
  │        Action: Restart both kubelet and device-plugin
  └─ NO → Likely partial discovery before crash
           Action: Check device-plugin logs, increase memory limit
```

---

## Gap Covered

### Gap 1.3: No GPU-Allocatable-vs-Actual Check

**Current situation:**
- No script compares K8s GPU capacity with hardware GPU count
- Device-plugin or GPU failures can go undetected
- Split-brain scenarios (K8s thinks different from reality) are invisible
- Scheduler places pods based on stale cached values
- Users submit GPU jobs that **fail silently** or **crash repeatedly**

**What this fills:**
- Direct comparison: K8s advertised capacity vs `nvidia-smi` actual count
- Detects device-plugin crashes or failures **immediately** (before pods fail)
- Catches GPUs that have fallen off the bus (Xid 79 errors)
- **Alerts on mismatches BEFORE** users submit jobs
- Prevents scenarios like:
  - "Cluster says 32 GPUs available, but device-plugin crashed → 0 usable"
  - "Job allocated GPU 8, but GPU 8 is dead → training crash"
  - "50% cluster capacity lost silently due to partial device-plugin discovery"

**Detection capability:**
```bash
# This check catches:
1. Device-plugin total crash: K8s=8, Hardware=8, But plugin=DOWN ❌
2. GPU hardware failure: K8s=8, Hardware=7 (Xid 79 detected) ❌
3. Partial discovery: K8s=4, Hardware=8 (50% capacity invisible) ❌
4. Complete plugin failure: K8s=0, Hardware=8 (100% capacity lost) ❌

# Alert triggers IMMEDIATELY when mismatch detected
# No need to wait for pod failures
```

**Impact when fixed:**
- Operators see GPU capacity mismatches in **seconds** (not hours)
- Root causes identified: device-plugin vs hardware failure vs partial recovery
- Prevents "silent" training failures (wrong results, crashes)
- **Priority: P2** (critical for reliability, medium urgency to implement)
# 7. GPU PCIe Link Width & Speed Check

## Understanding PCIe Lane Sharing (Critical for GPU Performance)

### How PCIe Lanes Work

```
Your CPU has: 16 PCIe 5.0 lanes total
Each lane: 2 GB/s bandwidth (PCIe 5.0 spec)
Total bandwidth: 16 lanes × 2 GB/s = 32 GB/s maximum

GPUs share these 16 lanes based on how many are installed.
```

### Lane Allocation Scenarios

**SCENARIO 1: Single GPU (most common for dedicated GPU nodes)**
```
CPU PCIe lanes: 16 available
GPU 0 allocation: 16 lanes
━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━
GPU 0 Link Width: x16 ✅ (full)
GPU 0 Bandwidth: 16 lanes × 2 GB/s = 32 GB/s ✅ (max performance)
━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━
```

**SCENARIO 2: Two GPUs sharing 16 lanes**
```
CPU PCIe lanes: 16 available
GPU 0 allocation: 8 lanes  |  GPU 1 allocation: 8 lanes
━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━
GPU 0 Link Width: x8 ✅ (expected for 2 GPUs)
GPU 0 Bandwidth: 8 lanes × 2 GB/s = 16 GB/s ✅ (normal)

GPU 1 Link Width: x8 ✅ (expected for 2 GPUs)
GPU 1 Bandwidth: 8 lanes × 2 GB/s = 16 GB/s ✅ (normal)
━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━
```

**SCENARIO 3: Four GPUs sharing 16 lanes**
```
CPU PCIe lanes: 16 available
GPU 0: 4 lanes | GPU 1: 4 lanes | GPU 2: 4 lanes | GPU 3: 4 lanes
━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━
Each GPU Link Width: x4 ✅ (expected for 4 GPUs)
Each GPU Bandwidth: 4 lanes × 2 GB/s = 8 GB/s ✅ (normal)
━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━
```

**SCENARIO 4: Eight GPUs sharing 16 lanes (dense configuration)**
```
CPU PCIe lanes: 16 available
GPU 0: 2 | GPU 1: 2 | GPU 2: 2 | GPU 3: 2 | GPU 4: 2 | GPU 5: 2 | GPU 6: 2 | GPU 7: 2
━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━
Each GPU Link Width: x2 ✅ (expected for 8 GPUs)
Each GPU Bandwidth: 2 lanes × 2 GB/s = 4 GB/s ✅ (normal, but limited)
━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━
```

### The Problem: GPU at WRONG Lane Width

**SCENARIO: GPU should be x8 but is x4 (DEGRADED)**
```
Expected config: 2 GPUs sharing 16 lanes → each should get 8 lanes
━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━
GPU 0 Link Width: x8 ✅ (expected)
GPU 0 Bandwidth: 8 lanes × 2 GB/s = 16 GB/s ✅

GPU 1 Link Width: x4 ❌ (DEGRADED! should be x8)
GPU 1 Bandwidth: 4 lanes × 2 GB/s = 8 GB/s ❌ (50% loss!)
━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━

ROOT CAUSES for degradation:
├─ GPU 1 slot not fully seated (bad contact)
├─ PCIe bifurcation disabled in BIOS
├─ GPU 1 power failure (needs both 6-pin connectors)
├─ Riser card/cable issue on GPU 1
└─ GPU 1 hardware failure (bad circuitry)
```

---

## Command with Query

**Check PCIe link width for each GPU:**
```bash
# Check GPU 0
nvidia-smi -q -i 0 | grep -E "Link Width|Link Speed"

# Check all GPUs
for i in {0..7}; do
  echo "GPU $i:"
  nvidia-smi -q -i $i 2>/dev/null | grep -E "Link Width|Link Speed" || echo "  GPU $i not found"
done
```

**Check GPU clock throttle reasons:**
```bash
# Check if GPU is being throttled and why
nvidia-smi -q -i 0 | grep -i "throttle"

# Monitor throttling in real-time
watch -n 1 'nvidia-smi -q -i 0 | grep -i "throttle"'
```

**Combined PCIe and throttle check:**
```bash
# Full diagnostic script
ssh <node-name> bash -c '
echo "=== PCIe LINK STATUS ===";
for i in {0..7}; do
  nvidia-smi -q -i $i 2>/dev/null | grep -E "Link Width|Link Speed" | sed "s/^/GPU $i: /" || break
done
echo "";
echo "=== THROTTLE REASONS ===";
for i in {0..7}; do
  nvidia-smi -q -i $i 2>/dev/null | grep -i "throttle" | sed "s/^/GPU $i: /" || break
done
'
```

---

## Expected Output

**Healthy output (all GPUs at correct lane width):**
```bash
$ nvidia-smi -q -i 0 | grep -E "Link Width|Link Speed"
Link Width: x8
Link Speed: 16.0 GB/s

$ nvidia-smi -q -i 1 | grep -E "Link Width|Link Speed"
Link Width: x8
Link Speed: 16.0 GB/s

✅ Status: PCIe HEALTHY
├─ GPU 0: x8 width, 16 GB/s (expected for 2 GPUs)
├─ GPU 1: x8 width, 16 GB/s (expected for 2 GPUs)
└─ No throttling detected
```

**Problem output #1 (GPU at reduced link width):**
```bash
$ nvidia-smi -q -i 0 | grep -E "Link Width|Link Speed"
Link Width: x8
Link Speed: 16.0 GB/s

$ nvidia-smi -q -i 1 | grep -E "Link Width|Link Speed"
Link Width: x4 ❌ (should be x8!)
Link Speed: 8.0 GB/s ❌ (should be 16 GB/s!)

❌ Status: PCIe DEGRADED
├─ GPU 0: x8 width, 16 GB/s ✅ (correct)
├─ GPU 1: x4 width, 8 GB/s ❌ (50% bandwidth loss!)
├─ Root cause: GPU 1 not fully seated or PCIe bifurcation disabled
├─ Impact: GPU 1 workloads run at 50% speed (data transfer bottleneck)
└─ Action: Reseat GPU, check BIOS bifurcation setting, check power connectors
```

**Problem output #2 (Throttling detected):**
```bash
$ nvidia-smi -q -i 0 | grep -i "throttle"
Clocks Throttle Reasons
  Current: Power Limit

$ nvidia-smi -q -i 0 | grep -E "Link Width|Link Speed"
Link Width: x16
Link Speed: 32.0 GB/s

⚠️ Status: GPU THROTTLED
├─ PCIe Link: x16, 32 GB/s (physically correct)
├─ But GPU clock limited due to: Power Limit ❌
├─ Impact: GPU running below max clock speed (thermal or power limit)
├─ GPU potential: Can do 2.5 GHz, but limited to 1.8 GHz
└─ Action: Check PSU capacity, thermal cooling, power cable connections
```

**Problem output #3 (All GPUs at x2 - severely degraded):**
```bash
$ for i in {0..7}; do 
    echo "GPU $i:"; 
    nvidia-smi -q -i $i | grep -E "Link Width|Link Speed"; 
  done

GPU 0:
Link Width: x2
Link Speed: 4.0 GB/s

GPU 1:
Link Width: x2
Link Speed: 4.0 GB/s

... (all show x2)

❌ Status: PCIe SEVERELY DEGRADED
├─ All 8 GPUs at x2 (should depend on config)
├─ Bandwidth per GPU: 4 GB/s (25% of normal x8 mode)
├─ Root cause: PCIe bifurcation disabled OR only 1 PCIe root complex active
├─ Impact: ALL GPU workloads run at reduced bandwidth (data transfer bottleneck)
└─ Action: Check BIOS settings, enable PCIe bifurcation, check PCIe controllers
```

---

## Risk

If NOT monitored:

- **GPU at reduced link width** → Bandwidth halved (or quartered), data transfer slow, training slower
- **Throttling undetected** → GPU running at reduced clock, throughput unknown, performance degradation silent
- **Bifurcation disabled** → All GPUs crippled to x2, cluster throughput 50-75% loss
- **Power limit throttling** → GPU thermally limited, PSU insufficient, job completion time increases
- **Silent performance loss** → Training takes 2x longer, cluster capacity appears lost, no alert

## Visual Illustration

```
SCENARIO: 2 GPUs expected to share 16 lanes equally

HEALTHY STATE:
CPU PCIe Root: 16 lanes total
├─ PCIe Switch: Bifurcation ENABLED
├─ GPU 0 Slot: 8 lanes ✅
│  ├─ Link Width: x8
│  └─ Bandwidth: 16 GB/s ✅
└─ GPU 1 Slot: 8 lanes ✅
   ├─ Link Width: x8
   └─ Bandwidth: 16 GB/s ✅
Result: Both GPUs at FULL performance ✅


DEGRADED STATE (GPU 1 reduced):
CPU PCIe Root: 16 lanes total
├─ PCIe Switch: Bifurcation ENABLED
├─ GPU 0 Slot: 8 lanes ✅
│  ├─ Link Width: x8
│  └─ Bandwidth: 16 GB/s ✅
└─ GPU 1 Slot: 4 lanes only ❌ (bad contact/power issue)
   ├─ Link Width: x4
   └─ Bandwidth: 8 GB/s ❌ (50% loss!)
Result: GPU 1 training is 50% slower ❌


SEVERELY DEGRADED (Bifurcation disabled):
CPU PCIe Root: 16 lanes total
├─ PCIe Switch: Bifurcation DISABLED ❌
├─ GPU 0 Slot: 2 lanes only
│  ├─ Link Width: x2
│  └─ Bandwidth: 4 GB/s ❌
├─ GPU 1 Slot: 2 lanes only
│  ├─ Link Width: x2
│  └─ Bandwidth: 4 GB/s ❌
└─ ... (all 8 GPUs at x2)
Result: ALL GPUs crippled, cluster throughput -75% ❌❌❌
```

---

## Gap Covered

### Gap 1.13: No PCIe Link Width/Speed Monitoring

**Current situation:**
- GPU PCIe link width/speed not monitored
- Degraded GPUs (running at x4 instead of x8) go undetected
- Throttling reasons (power, thermal) not tracked
- Performance degradation attributed to "slow cluster" (root cause hidden)
- One GPU at half bandwidth goes unnoticed, training just takes longer

**What this fills:**
- Link Width monitoring: Is each GPU at expected width? (x16, x8, x4, x2, x1)
- Link Speed monitoring: Is it reaching rated speed? (Gen3, Gen4, Gen5)
- Throttle tracking: Is GPU being limited? (Power, Thermal, Current, etc.)
- Expected vs actual comparison:
  - Single GPU: Should be x16
  - 2 GPUs: Should be x8 each
  - 4 GPUs: Should be x4 each
  - 8 GPUs: Should be x2 each

**Detection capability:**
```bash
Alerts when:
├─ GPU link width < expected for slot count ❌
├─ GPU link speed < Gen5 rated speed ❌
├─ Any throttle reason detected ⚠️
├─ Mismatch: GPU 0 is x8 but GPU 1 is x4 ❌
└─ Bifurcation disabled: All GPUs at x2 ❌
```

**Impact when fixed:**
- Catch hardware issues BEFORE job performance degrades (bad seating, power failure)
- Identify BIOS misconfigurations (bifurcation disabled)
- Distinguish between "job is slow" (maybe slow code) vs "GPU is throttled" (power/thermal issue)
- Prevent silent 50% performance loss on individual GPUs
- Understand true cluster capacity: x8 vs x4 bandwidth per GPU affects throughput

**Priority: P2** (affects job performance, medium urgency)

**Example incident:**

```
Symptom: "Training job A runs at 50% speed compared to job B on different node"

WITHOUT PCIe Link Check:
- Assume job A code is slower
- Spend 2 hours optimizing code
- No improvement (issue is PCIe bandwidth, not code) ❌

WITH PCIe Link Check:
- Job A node: GPU 0 x8, GPU 1 x4 (degraded!) ⚠️
- Job B node: GPU 0 x8, GPU 1 x8 (full speed) ✅
- Root cause: Job A GPU 1 not fully seated
- Action: Reseat GPU, verify full x8 link
- Job A now runs at full speed ✅ (5 minutes to fix)
```
# 8. Node Metrics Check (Infrastructure Health)

## Command with Query

**SSH to node and check all metrics at once:**
```bash
ssh <node-name> bash -c '
echo "=== DISK USAGE ==="; df -h | grep -E "^/dev|Filesystem"
echo "=== LOAD AVERAGE ==="; uptime | awk -F "load average:" "{print \$2}"
echo "=== MEMORY USAGE ==="; free -h | grep Mem
echo "=== PROCESS COUNT ==="; ps aux | wc -l
echo "=== SYSTEM UPTIME ==="; uptime
'
```

**Individual checks:**
```bash
# Disk usage (percent, inodes)
ssh <node-name> df -h

# Load average (should be < CPU count)
ssh <node-name> uptime

# Memory usage (available, used, percent)
ssh <node-name> free -h

# Process count (should be <300 for normal, >500 is warning)
ssh <node-name> ps aux | wc -l

# CPU info (core count)
ssh <node-name> nproc
```

**Check specific thresholds:**
```bash
# Script to monitor node metrics with thresholds
ssh <node-name> bash -c '
# Disk usage > 85%
disk_usage=$(df / | awk "NR==2 {print \$5}" | sed "s/%//")
[ $disk_usage -gt 85 ] && echo "⚠️ DISK: ${disk_usage}% (critical)"

# Load average > CPU count
load=$(uptime | awk -F "load average:" "{print \$2}" | awk "{print \$1}")
cpus=$(nproc)
[ $(echo "$load > $cpus" | bc) -eq 1 ] && echo "⚠️ LOAD: ${load} (>${cpus} CPUs)"

# Memory usage > 90%
mem_usage=$(free | awk "NR==2 {printf \"%.0f\", \$3/\$2*100}")
[ $mem_usage -gt 90 ] && echo "⚠️ MEMORY: ${mem_usage}% (critical)"

# Process count > 500
proc_count=$(ps aux | wc -l)
[ $proc_count -gt 500 ] && echo "⚠️ PROCESSES: ${proc_count} (high)"
'
```

## Expected Output

**Healthy node metrics:**
```bash
$ ssh vmi3565262 uptime
15:30:42 up 45 days, 3:22, 2 users, load average: 2.15, 2.08, 2.05

$ ssh vmi3565262 df -h | grep "^/dev"
/dev/sda1       100G  45G  55G  45% /
/dev/sdb1       500G  120G 380G 24% /data

$ ssh vmi3565262 free -h
             total  used  free  shared  buff/cache  available
Mem:          251G   95G  120G   2.0G     35G         150G

$ ssh vmi3565262 nproc
16

$ ssh vmi3565262 ps aux | wc -l
245

✅ Status: NODE METRICS HEALTHY
├─ Disk: 45% / (normal), 24% /data (normal)
├─ Load: 2.15 (normal for 16 CPUs)
├─ Memory: 38% used, 150G available (plenty)
└─ Processes: 245 (normal)
```

**Problem output #1 (Disk pressure):**
```bash
$ ssh vmi3565262 df -h | grep "^/dev"
/dev/sda1       100G  92G  8G  92% /
/dev/sdb1       500G  485G 15G 97% /data

❌ Status: DISK CRITICAL
├─ Root disk: 92% full (can't write temp files)
├─ Data disk: 97% full (K8s pod storage exhausted)
├─ Impact: Pods crash with "No space left on device"
├─ Device-plugin may fail: Can't allocate GPU memory mapped files
└─ Action: Delete old logs, clean up container images, expand storage
```

**Problem output #2 (High load / CPU saturation):**
```bash
$ ssh vmi3565262 uptime
15:45:22 up 45 days, 3:37, 1 user, load average: 24.5, 23.8, 22.1

$ ssh vmi3565262 nproc
16

⚠️ Status: HIGH LOAD
├─ Load: 24.5 (should be < 16 CPUs)
├─ Situation: 1.5x oversubscribed
├─ Impact: All processes slow, GPU workloads get less CPU
├─ Cause: Too many containers, busy-loop processes, disk I/O wait
└─ Action: Reduce pod density, check for runaway processes
```

**Problem output #3 (Memory pressure):**
```bash
$ ssh vmi3565262 free -h
             total  used   free    shared  buff/cache  available
Mem:          251G   248G  2.0G    5.0G    1.0G        1.5G

⚠️ Status: MEMORY CRITICAL
├─ Memory used: 98% (only 1.5G available)
├─ Impact: Pods OOMKilled randomly
├─ Kubelet may evict pods: Runs out of memory
├─ Device-plugin may crash: Can't allocate memory for GPU operations
└─ Action: Migrate workloads off node, increase node memory
```

**Problem output #4 (Process explosion):**
```bash
$ ssh vmi3565262 ps aux | wc -l
1247

⚠️ Status: PROCESS COUNT HIGH
├─ Processes: 1247 (should be <300-400)
├─ PID resource limit: May hit soon
├─ Impact: New pods can't start
├─ Symptoms: "Cannot allocate memory" or "Resource temporarily unavailable"
└─ Action: Kill orphaned processes, restart Kubelet
```

## Risk

If NOT monitored:

- **Disk full** → Pods crash with "No space left", device-plugin GPU memory mapping fails, cluster becomes unstable
- **High load** → GPU workloads get starved of CPU, training slower, throughput reduced
- **Memory exhausted** → Pods OOMKilled randomly, Kubelet evicts pods, GPU memory can't be managed properly
- **Process explosion** → Node hits PID limits, new pods can't start, cluster capacity lost
- **Silent degradation** → Node slowly fills up (disk) or leaks processes, one day it crashes

## Visual Illustration

```
HEALTHY NODE:
CPU: ████░░░ 50% load (healthy)
MEM: ██████░░ 60% used (healthy)
DSK: ███░░░░░ 30% full (healthy)
PCS: ░░░░░░░░ 245 processes (normal)
Result: Everything works ✅


DISK PRESSURE:
CPU: ███░░░░░ 30% load
MEM: ███░░░░░ 30% used
DSK: ████████░ 92% full ❌ (can't write)
PCS: ░░░░░░░░ 240 processes
Result: Pods crash "No space left on device" ❌


MEMORY PRESSURE:
CPU: ███░░░░░ 30% load
MEM: ████████░ 98% used ❌ (only 1.5G free)
DSK: ███░░░░░ 40% full
PCS: ░░░░░░░░ 280 processes
Result: Pods OOMKilled, device-plugin crashes ❌


LOAD SATURATION:
CPU: ████████░ 150% load ❌ (oversubscribed)
MEM: ░░░░░░░░ 20% used
DSK: ░░░░░░░░ 20% full
PCS: ░░░░░░░░ 400 processes
Result: All workloads slow, GPU training throughput drops ⚠️


PROCESS EXPLOSION:
CPU: ░░░░░░░░ 10% load
MEM: ░░░░░░░░ 15% used
DSK: ░░░░░░░░ 20% full
PCS: ████████░ 1247 processes ❌ (too many)
Result: Node may hit PID limit, new pods can't start ❌
```

## Understanding: Why Node Metrics Matter for GPU Clusters

```
GPU Workload needs:
├─ CPU: Run CUDA kernels, manage GPU operations
├─ Memory: Stage data, GPU memory mapping, driver overhead
├─ Disk: Write training checkpoints, temporary files
└─ Process slots: Kubelet, device-plugin, GPU containers

If node runs out of ANY resource:
├─ Disk full → GPU memory mapping fails (can't allocate device memory)
├─ Memory exhausted → Device-plugin crashes (no memory for operations)
├─ Load too high → GPU kernels starve for CPU (throughput drops)
└─ Process limit → New GPU pods can't start (no PID available)

Result: GPU cluster becomes UNRELIABLE
```

## Gap Covered

### Gap 1.11: No Node Metrics Monitoring

**Current situation:**
- Nodes slowly fill up (disk, memory, processes) undetected
- Crashes happen suddenly when thresholds hit
- Device-plugin fails due to node resource exhaustion
- GPU workloads degraded but no visibility into why (load/memory)
- No connection made between node metrics and GPU failures

**What this fills:**
- Disk usage on all mount points (/, /data, /var, etc.)
- Load average vs CPU count (is node oversubscribed?)
- Memory usage vs available (can containers get memory?)
- Process count (hitting PID limits?)
- Early warning before node becomes unusable

**Detection capability:**
```bash
Thresholds to alert:
├─ Disk > 85% (warning)
├─ Disk > 95% (critical)
├─ Load > CPU count (warning)
├─ Memory used > 90% (warning)
├─ Memory used > 98% (critical)
├─ Processes > 500 (warning)
└─ Processes > 1000 (critical)
```

**Impact when fixed:**
- Operators see node resource exhaustion BEFORE workloads fail
- Prevents cascading failures: Disk full → device-plugin crash → GPU capacity lost
- GPU workload performance monitoring: Understand throughput drop due to oversubscription
- Predictive maintenance: Know when to drain node or add storage
- **Priority: P2** (affects cluster stability, medium urgency)

**Example incident chain:**

```
Day 1: Disk usage 70% (not monitored)
Day 3: Disk usage 85% (not monitored)
Day 5: Disk usage 92% (not monitored)
Day 7: Container tries to write → "No space left on device" ❌
       → Pod crashes
       → Kubelet restart
       → Device-plugin fails to reconnect (needs disk space for temp files)
       → GPU capacity shows 0
       → 25% cluster capacity lost until human investigates

WITH NODE METRICS CHECK:
Day 1: Alert: Disk 70%, cleanup needed
Day 3: Alert: Disk 85%, urgent cleanup
Day 5: Alert: Disk 92%, drain or expand before failure
Day 7: Planned maintenance window, issue prevented ✅
```
