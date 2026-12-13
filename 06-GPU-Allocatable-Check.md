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
