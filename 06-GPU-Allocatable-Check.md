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

SPLIT-BRAIN SCENARIO (Device-Plugin Crashed):
┌─────────────────────────────────────────┐
│          Kubernetes (Scheduler)         │
│  Allocatable GPU capacity: 8 GPUs       │
│  (cached from last device-plugin update)│
└────────────────────┬────────────────────┘
                     │ DISCONNECT!
                     │ (device-plugin not running)
┌────────────────────▼────────────────────┐
│          Node Hardware                  │
│  nvidia-smi -L → 8 GPUs ✅ (working!)   │
│  But K8s doesn't know about them        │
└─────────────────────────────────────────┘

RESULT:
├─ Scheduler sees: 0 GPUs (thinks they're unavailable)
├─ Hardware has: 8 GPUs (actually available)
├─ Impact: Job requesting 1 GPU → FailedScheduling
└─ User impact: "Cluster out of GPU capacity" (but it's not!)

ANOTHER SPLIT-BRAIN (GPU Failed):
┌─────────────────────────────────────────┐
│          Kubernetes (Scheduler)         │
│  Allocatable GPU capacity: 8 GPUs       │
│  (doesn't know GPU 8 fell off bus)      │
└────────────────────┬────────────────────┘
                     │
┌────────────────────▼────────────────────┐
│          Node Hardware                  │
│  nvidia-smi -L → 7 GPUs ✅ (1 missing)  │
│  GPU 8 → fallen off PCIe bus (Xid 79)   │
└─────────────────────────────────────────┘

RESULT:
├─ Scheduler sees: 8 GPUs (but 1 is broken)
├─ Pod gets scheduled → allocated GPU 8 (broken)
├─ CUDA init fails OR silent data corruption
└─ User impact: Training crash or wrong results
```

## Gap Covered

### Gap 1.3: No GPU-Allocatable-vs-Actual Check

**Current situation:**
- No script compares K8s GPU capacity with hardware GPU count
- Device-plugin or GPU failures can go undetected
- Split-brain scenarios (K8s thinks different from reality) are invisible
- Scheduler places pods based on stale cached values

**What this fills:**
- Direct comparison: K8s advertised capacity vs `nvidia-smi` actual count
- Detects device-plugin crashes or failures
- Catches GPUs that have fallen off the bus
- Alerts on capacity mismatches before pods fail
- **Priority: P2** (affects GPU scheduling reliability)
