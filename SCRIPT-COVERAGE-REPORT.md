# Monitoring Script Coverage & Gap Report

**Date:** 2026-12-12  
**Status:** Current state audit of existing scripts  
**Purpose:** Document what each script monitors, what it should catch, what it actually misses, and the bugs causing failures

---

## Executive Summary

The repo contains **14 monitoring scripts** across 3 layers:
- **Kubernetes layer** (3 scripts): pod status, pending, restarts
- **GPU hardware layer** (6 scripts): GPU status, memory, temperature, NVLink, row-remaps, Xid errors
- **Network/Infrastructure layer** (3 scripts): latency, packet loss, PSU status
- **Alerting** (2 handlers): Sensu → Teams/Slack webhook

**Key finding:** 6 out of 14 scripts have bugs that make them report **FALSE OK** on real problems — meaning they're worse than useless (they create false confidence).

---

## Layer 1: Kubernetes Pod Monitoring

### Script: `check-pod-status.sh`

**What it claims to do:**
```
"Check pod status in a namespace and alert if any are Pending or Failed"
```

**What it actually checks:**
```bash
kubectl get pods -n <namespace> -o json
├─ Counts pods with .status.phase == "Pending"
├─ Counts pods with .status.phase == "Failed"
└─ Reports "OK" if none found
```

**Expected output (healthy):**
```
OK: All pods are running or completed in namespace gpu-operator
Exit code: 0
```

**Expected output (problem):**
```
CRITICAL: Pods in bad states in namespace gpu-operator:
  device-plugin-abc123 (Pending)
  dcgm-exporter-xyz789 (Failed)
Exit code: 2
```

**What it MISSES:**

| Condition | Reality | Script sees | Why missed |
|---|---|---|---|
| `CrashLoopBackOff` | Pod is broken, can't start | Phase = `Running` | Only checks `.status.phase`, not `containerStatuses[].state.reason` |
| `ImagePullBackOff` | Can't pull container image | Phase = `Pending` | But doesn't tell you *why* it's pending, just that it is |
| `Ready=False` | Pod is running but not healthy | Phase = `Running` | Doesn't check `.status.conditions[].ready` |
| `NotReady` from node failure | Pod's node is down | Phase = `Running` (for 5 minutes) | Checks pod, not node condition; node controller hasn't evicted yet |
| Pod exists but no container initialized | Pod stuck initializing | Phase varies | Doesn't check `initContainers` status |

**Bugs found:**

**Bug 2.14:** Only reads `.status.phase`, never container waiting reason
```bash
# Current code (line 32):
while IFS=: read -r name status; do
    if [[ "$status" == "Pending" || "$status" == "Failed" ]]; then
        critical_pods+=("$name ($status)")
    fi
done <<< "$(echo "$pods" | jq -r '.items[] | "\(.metadata.name):\(.status.phase)"')"

# Missing: container state check
# Should also check: .status.containerStatuses[].state.waiting.reason
```

**Bug 2.12 (from earlier):** No exit-code check on `kubectl`
```bash
# If kubectl fails (API server unreachable), error conflates with "namespace not found"
# Error message: "Namespace does not exist or you lack permissions"
# But might actually be: "API server is down"
```

---

### Script: `check-pod-pending.sh`

**What it claims to do:**
```
"Alert if pods are stuck in Pending state for 3-5 minutes in a namespace"
```

**What it actually checks:**
```bash
kubectl get pods -n <namespace> --field-selector=status.phase=Pending -o json
├─ Filters for pods with .status.startTime != null
├─ Calculates age: (now - startTime) in seconds
├─ Counts pods: age <= 180s (3 min) or age <= 300s (5 min)
└─ Reports WARNING if 2+ pods in 3 min, CRITICAL if 5+ in 5 min
```

**Expected output (healthy):**
```
OK: No pending pods in the last 3-5 minutes.
Exit code: 0
```

**Expected output (problem):**
```
CRITICAL: There are 5 pending pods in the last 5 minutes.
Exit code: 2
```

**What it MISSES:**

| Condition | Why it's bad | Script catches it? | Why not? |
|---|---|---|---|
| Pod completely stuck for 1 hour (not 5 min) | GPU capacity exhausted, nothing will ever schedule this | NO — age > 300s | Age buckets capped at ≤300s, no "older" bucket (bug 2.4) |
| Pod truly unschedulable (never got startTime) | Scheduler rejected it immediately, waiting forever | NO | Filters on `status.startTime != null`, which excludes unscheduled pods (bug 2.3) |
| Pod pending with no reason attached | Generic Pending state, no diagnostic info | YES (counts it) | But doesn't give the *reason* why (not `FailedScheduling` etc.) |
| Pods pending because quota exhausted | Admission control rejected it | NO | Quota rejections don't create pods at all (gap 1.7) |

**Bugs found:**

**Bug 2.3:** Filters on `status.startTime != null`
```bash
# Line 20:
PENDING_AGE=$(echo "$PENDING_PODS" | jq -r '.items[] | select(.status.startTime != null) | .status.startTime' | while read start_time; do

# Problem: Truly unschedulable pods have NO startTime
# The exact case this check is meant for (GPU exhaustion) is filtered out!
# Scenario: 10 pods trying to schedule, can't get GPUs
#          None of them have startTime yet
#          Script filters them all out, sees nothing, reports OK
```

**Bug 2.4:** Age buckets capped at 300s
```bash
# Lines 28-29:
COUNT_3MIN=$(echo "$PENDING_AGE" | awk -v time_limit=180 '$1 <= time_limit' | wc -l)
COUNT_5MIN=$(echo "$PENDING_AGE" | awk -v time_limit=300 '$1 <= time_limit' | wc -l)

# Problem: A pod pending for 1 hour (3600 seconds) is counted in NEITHER bucket
# Falls through, invisible
# Script reports: "OK: No pending pods in the last 3-5 minutes"
# But there's a pod stuck for AN HOUR
```

---

### Script: `check-pod-restarts.sh`

**What it claims to do:**
```
"Alert if a pod restarts more than 2x in 10 minutes (WARNING)
 or more than 5x in 5 minutes (CRITICAL)"
```

**What it actually checks:**
```bash
kubectl get pods -n <namespace> -o json
├─ For each pod + container:
│  └─ Reads: restartCount, lastState.terminated.finishedAt
├─ Calculates age: (now - finishedAt)
├─ Checks: restartCount >= 2 AND age <= 10 min → WARNING
└─ Checks: restartCount >= 5 AND age <= 5 min → CRITICAL
```

**Expected output (healthy):**
```
OK: No pods exceeded restart thresholds in namespace default.
Exit code: 0
```

**Expected output (problem):**
```
CRITICAL: Pod gpu-job-0 restarted 7 times, last 2 min ago
WARNING: Pod training-pod-1 restarted 3 times, last 8 min ago
Exit code: 2 (highest severity)
```

**What it MISSES:**

| Condition | Reality | Script catches? | Why? |
|---|---|---|---|
| Pod crash-looping RIGHT NOW | Pod is broken, needs immediate action | MAYBE NOT | Depends on timing: only counts if restart happened in the last 5-10 min |
| Restart with no timestamp | Container restarted but no termination record | NO | Filters on `finishedAt != null`, misses cases without records |
| Many old restarts (10+ total) | Pod has chronic issues | NO | Only looks at restarts in time window, ignores total count |

**Bugs found:**

**Bug 2.1 (CRITICAL — FALSE OK):** Subshell after pipe
```bash
# Lines 35-55:
echo "$PODS_JSON" | jq -r '.items[] | .metadata.name as $pod | .status.containerStatuses[]? | 
  "\($pod) \(.restartCount) \(.lastState.terminated.finishedAt // "null")"' | while read -r pod restartCount finishedAt; do
    # ... loop body updates CRITICAL_MSGS and WARNING_MSGS
done

# CRITICAL BUG: The `while read` loop runs in a SUBSHELL (right side of pipe)
# Subshell variables don't survive outside the pipe
# Lines 58-67:
if [[ -n "$CRITICAL_MSGS" ]]; then   # Always EMPTY because subshell's value is lost!
    echo -e "$CRITICAL_MSGS"
    exit 2
elif [[ -n "$WARNING_MSGS" ]]; then   # Always EMPTY!
    echo -e "$WARNING_MSGS"
    exit 1
else
    echo "OK: No pods exceeded restart thresholds in namespace '$NAMESPACE'."
    exit 0  # ← ALWAYS exits here, even with 10 crashing pods!
fi
```

**Impact:** A pod restarting 10 times → script ALWAYS reports `OK` and exits 0, **every single run**.

---

## Layer 2: GPU Hardware Monitoring

### Script: `check-gpu-status.sh`

**What it claims to do:**
```
"Alert if GPU utilization, memory, or temperature are abnormal"
```

**What it actually checks:**
```bash
nvidia-smi --query-gpu=index,name,utilization.gpu,utilization.memory,temperature.gpu

Thresholds:
  - GPU util: OK (not checked as threshold, just reported)
  - Memory util > 95% → CRITICAL
  - Temperature > 85°C → CRITICAL
  - GPU util > 100% (impossible, sanity check)
```

**Expected output (healthy):**
```
OK: All GPUs are healthy
Exit code: 0
```

**Expected output (problem):**
```
CRITICAL: Issues detected in GPUs:
  - GPU 0 (Tesla A100): GPU Util=45%, Mem Util=97%, Temp=65°C
  - GPU 3 (Tesla A100): GPU Util=12%, Mem Util=12%, Temp=92°C
Exit code: 2
```

**What it MISSES:**

| Condition | Why it matters | Script catches? | Why not? |
|---|---|---|---|
| GPU running at x4 PCIe (25% bandwidth) | 4x slower throughput, training becomes slow | NO | No PCIe link width check (gap 1.13) |
| GPU thermal throttling (clock reduced) | Performance silently drops 30-40% | NO | Only checks raw temp, not clock speed or throttle reason |
| GPU power throttling (PSU limited) | Clock reduced due to power cap, not temp | NO | No power throttle check |
| GPU Xid error (fatal fault) | GPU fallen off bus, completely broken | NO | Separate script needed (but that one has bugs too) |
| One GPU in multi-GPU setup slower | Sync Boost kicks in, all GPUs slow down | PARTIALLY | Doesn't distinguish which GPU is slow |

**Bugs found:**

**Bug 2.13:** Duplicate temperature logic with inconsistent thresholds
```bash
# check-gpu-status.sh line 28:
if [[ $mem_util -gt 95 || $temp -gt 85 || $gpu_util -gt 100 ]]; then

# check-gpu-temperature.sh lines 3-4:
warning_threshold=${1:-70}
critical_threshold=${2:-90}

# TWO DIFFERENT THRESHOLDS FOR SAME METRIC!
# check-gpu-status: 85°C = CRITICAL
# check-gpu-temperature: 70°C = WARNING, 90°C = CRITICAL

# If a GPU reaches 87°C:
#   check-gpu-status.sh reports: CRITICAL
#   check-gpu-temperature.sh reports: WARNING
# On-call doesn't know which to trust
```

---

### Script: `check-gpu-temperature.sh`

**What it claims to do:**
```
"Alert if any GPU exceeds temperature thresholds
 (default: 70°C warning, 90°C critical)"
```

**What it actually checks:**
```bash
nvidia-smi --query-gpu=temperature.gpu --format=csv,noheader,nounits
├─ For each GPU temperature value
├─ Sorts in descending order
└─ Checks highest against thresholds
```

**Expected output (healthy):**
```
OK: All GPUs below warning threshold
Exit code: 0
```

**Expected output (problem):**
```
CRITICAL: GPU temperature above critical threshold
Exit code: 2
```

**What it MISSES:**

| Condition | Why it matters | Script catches? | Why not? |
|---|---|---|---|
| Thermal throttling active | GPU reducing clocks, performance dropping | NO | Only checks raw temp number, not clock or throttle reason (gap 1.13) |
| Cooler failure (fan stuck) | GPU will keep heating until it throttles or dies | MAYBE (if already hot) | Only catches *after* temp gets high, not *why* it's high |
| Which GPU is hot? | On-call needs to know to replace cooler/GPU | NO | Doesn't include GPU index in alert (bug 2.14) |

**Bugs found:**

**Bug 2.14 (from check-gpu-status.sh too):** No GPU index in alert
```bash
# Line 17:
echo "CRITICAL: GPU temperature above critical threshold"
# Doesn't say WHICH GPU!
# On-call has to manually run nvidia-smi again to find out

# Should include:
# "CRITICAL: GPU 3 temperature 91°C above critical threshold (90°C)"
```

---

### Script: `check-gpu-memory.sh`

**What it claims to do:**
```
"Alert if GPU memory utilization exceeds thresholds
 (default: 75% warning, 90% critical)"
```

**What it actually checks:**
```bash
nvidia-smi --query-gpu=index,memory.used,memory.total

For each GPU:
  memory_utilization = (used * 100) / total
  if util >= 90% → CRITICAL
  elif util >= 75% → WARNING
  else → OK
```

**Expected output (healthy):**
```
OK: GPU 0 memory utilization is 45%
OK: GPU 1 memory utilization is 38%
...
Exit code: 0
```

**Expected output (problem):**
```
CRITICAL: GPU 0 memory utilization is 94%
WARNING: GPU 1 memory utilization is 78%
...
Exit code: 2
```

**What it MISSES:**

| Condition | Why it matters | Script catches? | Why not? |
|---|---|---|---|
| Memory fragmentation (lots of small allocations) | Total free space exists but no contiguous block | NO | Only checks used %, not fragmentation |
| Persistent zombie allocations | Old job didn't free memory, holding it | MAYBE | Depends on if util is high enough to trigger threshold |
| Uncorrectable ECC error in memory | GPU memory chip failing, corrupting data | NO | Separate script needed (but it has bugs too) |

**Bugs found:**

**Bug 2.5:** Exit code downgraded by later GPU with lower severity
```bash
# Lines 17-30:
exit_code=0
while IFS=',' read -r index memory_used memory_total; do
  memory_utilization=$((memory_used * 100 / memory_total))

  if [ $memory_utilization -ge $critical_threshold ]; then
    echo "CRITICAL: GPU $index memory utilization is ${memory_utilization}%"
    exit_code=2
  elif [ $memory_utilization -ge $warning_threshold ]; then
    echo "WARNING: GPU $index memory utilization is ${memory_utilization}%"
    exit_code=1  # ← BUG: Can downgrade CRITICAL→WARNING
  else
    echo "OK: GPU $index memory utilization is ${memory_utilization}%"
  fi
done <<< "$output"

# Scenario:
# GPU 0: 94% util → "CRITICAL" → exit_code=2
# GPU 1: 80% util → "WARNING" → exit_code=1 (overwrites!)
# GPU 2: 50% util → "OK" → exit_code=0 (keeps as 1 from above, happens to be 0 here too)
#
# Final exit: 1 (WARNING)
# But should be: 2 (CRITICAL) because GPU 0 is critical!
```

---

### Script: `check-gpu-rowremaps.sh`

**What it claims to do:**
```
"Alert if GPU has ECC memory errors or row remap failures"
```

**What it actually checks:**
```bash
nvidia-smi -q -i <gpu> | grep -A 5 'Remapped Rows'

Extracts:
  - Correctable Error count
  - Uncorrectable Error count
  - Pending remaps
  - Remapping Failure occurred?

If any are non-zero/Yes → CRITICAL
Else → OK
```

**Expected output (healthy):**
```
OK: No row remap errors on any GPU.
Exit code: 0
```

**Expected output (problem):**
```
CRITICAL: One or more GPUs have row remap errors.
Exit code: 2
```

**What it MISSES:**

| Condition | Why it matters | Script catches? | Why not? |
|---|---|---|---|
| Remap count increasing over time | Memory degrading, more errors accumulating | NO | Only checks current count, not trend |
| Remap count hit max (usually 64 rows) | GPU memory is now fully degraded, unusable | MAYBE (if any remaps at all) | But doesn't tell you if it's 1 remap or 64 |
| Which GPU is failing? | Need to know which one to replace | NO | Doesn't associate error with GPU in alert |

**Bugs found:**

**Bug 2.2 (CRITICAL — FALSE OK):** `error_found` reset on each GPU
```bash
# Lines 10-41:
error_found=0

for ((i=0; i<$num_gpus; i++)); do
    # ... extract remap info for GPU $i
    
    if [ "$correctable" -eq 0 ] && [ "$uncorrectable" -eq 0 ] && [ "$pending" == "No" ] && [ "$failure" == "No" ]; then
        error_found=0  # ← LINE 36: Resets to 0 on clean GPU!
    else
        error_found=1
    fi
done

# Line 44:
if [ "$error_found" -eq 1 ]; then

# Scenario:
# GPU 0: has uncorrectable errors → error_found=1
# GPU 1: clean, no errors → error_found=0 (overwrites the 1!)
# GPU 2: clean → error_found=0
# ... all clean ones overwrite the error flag
# Final: error_found=0, reports "OK" even though GPU 0 had errors!
```

---

### Script: `check-gpu-nvlinkstatus.sh`

**What it claims to do:**
```
"Check all NVLink connections between GPUs
 Alert if any link is inactive (0 GB/s throughput)"
```

**What it actually checks:**
```bash
nvidia-smi nvlink -i <gpu>

For each link:
  if throughput == "0.000 GB/s" → INACTIVE
  else → ACTIVE

If any INACTIVE → CRITICAL
Else → OK
```

**Expected output (healthy):**
```
  Link 0: ACTIVE (25.78 GB/s)
  Link 1: ACTIVE (25.78 GB/s)
  ... (more links)
OK: All NVLinks are functioning correctly.
Exit code: 0
```

**Expected output (problem):**
```
  Link 0: ACTIVE (25.78 GB/s)
  Link 1: INACTIVE               ← One link is dead
  Link 2: ACTIVE (25.78 GB/s)
  ... (more links)
CRITICAL: One or more NVLinks are down.
Exit code: 2
```

**What it MISSES:**

| Condition | Why it matters | Script catches? | Why not? |
|---|---|---|---|
| NVLink degraded (5 GB/s instead of 25) | Link is working but slow | NO | Only checks for 0 GB/s, not degradation |
| NVLink flapping (intermittently down) | Loose cable or connector issue | NO | Only checks once, doesn't detect intermittent failures |
| Driver doesn't support nvlink query | nvidia-smi command fails silently | MAYBE (reports OK) | No error handling if `nvidia-smi nvlink` fails (bug 2.7) |

**Bugs found:**

**Bug 2.7 (CRITICAL — FALSE OK):** No nvidia-smi guard
```bash
# Line 7:
num_gpus=$(nvidia-smi --query-gpu=name --format=csv,noheader | wc -l)

# Line 11:
nvlink_info=$(nvidia-smi nvlink -i $gpu)

# If nvidia-smi crashes or is missing:
# - num_gpus = 0
# - Loop never runs
# - error_found stays false
# - Reports: "OK: All NVLinks are functioning correctly"
# 
# WRONG! GPU is completely down, NVLink inaccessible!

# Should check:
# if ! command -v nvidia-smi &> /dev/null; then
#     echo "CRITICAL: nvidia-smi not found"
#     exit 2
# fi
```

**Bug 2.8:** Hardcoded output format
```bash
# Line 28:
if [[ "$throughput" == "0.000 GB/s" ]]; then

# Problem: If driver updates output format:
#   "0 GB/s" (no decimals)
#   "0.00 GB/s" (different decimals)
#   "Link down" (new message)
# → Regex won't match, false OK

# Should use regex instead:
# if [[ "$throughput" =~ ^0(\.[0-9]+)? ]]; then
```

---

### Script: `check-gpu-xiderrors.sh`

**What it claims to do:**
```
"Alert if GPU Xid errors appear in kernel log (dmesg)
 Xid errors indicate GPU faults"
```

**What it actually checks:**
```bash
sudo dmesg | grep -i 'NVRM: Xid' | wc -l

if count > 0 → CRITICAL
else → OK
```

**Expected output (healthy):**
```
OK: No XID Errors found in dmesg
Exit code: 0
```

**Expected output (problem):**
```
CRITICAL: XID Errors found in dmesg
Exit code: 2
```

**What it MISSES:**

| Condition | Why it matters | Script catches? | Why not? |
|---|---|---|---|
| Xid error from 3 days ago (already fixed) | Old error, not current problem | YES (counts it) | Counts ALL Xid lines since boot, never resets; stuck CRITICAL (bug 2.9) |
| Benign Xid codes (e.g., Xid 13, graphics glitch) | Doesn't require immediate action | YES (alerts) | Treats all Xid codes same; no severity filtering (bug 2.9) |
| Fatal Xid codes (e.g., Xid 79, GPU fallen off bus) | GPU completely lost, needs replacement | YES (might catch) | But indistinguishable from benign Xid 13 |
| Permission denied on sudo dmesg | Can't read dmesg | YES (reports OK) | No exit-code check on sudo; sees nothing, assumes OK (bug 2.8) |

**Bugs found:**

**Bug 2.8:** No exit-code check on `sudo dmesg`
```bash
# Line 7:
xid_errors=$(sudo dmesg | grep -i 'NVRM: Xid' | wc -l)

# If sudo fails (permissions, sudoers misconfigured):
# - Command errors/prompts
# - grep sees nothing
# - count = 0
# - Script reports: "OK: No XID Errors found in dmesg"
# 
# WRONG! Actually CAN'T ACCESS dmesg!

# Should check:
# xid_errors=$(sudo dmesg 2>&1 | grep -i 'NVRM: Xid' | wc -l)
# if [ $? -ne 0 ]; then
#     echo "UNKNOWN: Cannot read dmesg (permission denied?)"
#     exit 3
# fi
```

**Bug 2.9 (CUMULATIVE):** Counts all Xid lines since boot, never resets
```bash
# Line 7:
xid_errors=$(sudo dmesg | grep -i 'NVRM: Xid' | wc -l)

# Problem: Xid count only goes up, never down
# Scenario:
#   Day 1: One Xid error happens → check runs → count=1 → CRITICAL
#   Day 2: Error is long past, GPU is fine → check runs → count=1 (same) → CRITICAL
#   Day 30: Still shows count=1 → CRITICAL
#
# Result: Alert fatigue or ignored forever
#
# Also: No severity filtering
#   Xid 13 (benign graphics error) → CRITICAL
#   Xid 79 (fatal, GPU off bus) → CRITICAL
#   Both treated identically!

# Should use watermark or only check recent errors:
# xid_errors=$(dmesg -T | grep $(date -d '1 hour ago' +%Y-%m-%d) | grep -i 'NVRM: Xid' | wc -l)
```

---

## Layer 3: Infrastructure Monitoring

### Script: `check-psu-status.sh`

**What it claims to do:**
```
"Check PSU (Power Supply Unit) status via IPMI
 Alert if any PSU is not OK"
```

**What it actually checks:**
```bash
/usr/bin/ipmitool sdr | grep PS._Status | grep -v " ok$"

if output is empty → "All PSUs OK"
else → "PSU not OK"
```

**Expected output (healthy):**
```
All PSUs OK
Exit code: 0
```

**Expected output (problem):**
```
PSU not OK: PS1_Status 0x01, PS2_Status 0x02
Exit code: 2
```

**What it MISSES:**

| Condition | Why it matters | Script catches? | Why not? |
|---|---|---|---|
| ipmitool not installed | Can't check PSU at all | NO (false OK) | No error handling, assumes tool works (bug 2.11) |
| BMC unreachable | Can't communicate with power monitoring | NO (false OK) | Same as above |
| Vendor-specific sensor name | Different hardware has different names | MAYBE | Hardcoded grep for "PS._Status" (Dell/Supermicro specific) (bug 2.11) |
| PSU failing but still reporting "ok" | Hardware bug in sensor reporting | ALWAYS OK | IPMI sensor says it's fine, script trusts it |

**Bugs found:**

**Bug 2.11:** No exit-code check on `ipmitool`; vendor-specific sensor naming
```bash
# Line 3:
status=$( /usr/bin/ipmitool sdr | grep PS._Status | grep -v " ok$" )

# Problem 1: No check if ipmitool succeeded
# If ipmitool fails (BMC unreachable, driver not loaded):
# - status=""
# - Script reports: "All PSUs OK"
# - Actually: "can't check PSU at all"

# Problem 2: Sensor naming varies by vendor
# Dell/Supermicro: "PS1_Status", "PS2_Status"
# HPE: "PSU1 Status", "PSU2 Status"  ← Won't match!
# Lenovo: Different names still
#
# On non-Dell hardware, grep finds nothing, reports "All PSUs OK"
# Even if both PSUs are actually dead!

# Should:
# ipmitool sdr > /tmp/ipmi.txt 2>&1
# if [ $? -ne 0 ]; then
#     echo "UNKNOWN: ipmitool failed or BMC unreachable"
#     exit 3
# fi
# Check for MULTIPLE possible vendor names
```

---

### Script: `check-latency.sh`

**What it claims to do:**
```
"Ping a list of hosts and alert if latency exceeds thresholds
 (default: 100ms warning, 200ms critical)"
```

**What it actually checks:**
```bash
For each host in comma-separated list:
  ping -c 4 -q <host>
  Extract avg latency from rtt line
  
  if latency >= 200ms → CRITICAL
  elif latency >= 100ms → WARNING
  else → OK
```

**Expected output (healthy):**
```
PING OK - All hosts within threshold: host1 (25ms) host2 (18ms) host3 (22ms)
Exit code: 0
```

**Expected output (problem):**
```
PING CRITICAL - 1 hosts exceeded critical threshold: host3 (250ms)
Exit code: 2
```

**What it MISSES:**

| Condition | Why it matters | Script catches? | Why not? |
|---|---|---|---|
| Host completely unreachable (network down) | Cannot reach node at all | YES (counts as critical) | But only if ping times out |
| One host hanging (ping takes 30 sec) | Ties up the check, makes it slow | MAYBE | No ping deadline, can hang for default OS timeout (~30s) (bug 2.12) |
| Intermittent packet loss (makes latency spiky) | Average looks OK but packet loss isn't checked | PARTIAL | Separate script needed for packet loss |
| Host responding slowly on purpose | Intentional slowdown (rate limiting) | YES (reports high latency) | But doesn't distinguish from network problem |

**Bugs found:**

**Bug 2.12:** No ping deadline; runs serially
```bash
# Line 19:
LATENCY=$(ping -c 4 -q "$HOST" | awk -F'/' '/^rtt/ { print $5 }')

# Problem 1: No -W (deadline) flag
# If a host is unresponsive, ping waits for default OS timeout
# Default is usually 30-120 seconds per host
# With 10 hosts, check can take 5+ minutes!

# Problem 2: Runs hosts serially
# for HOST in "${HOSTS[@]}"; do
#     ping ...  ← One at a time
# done
# If host 1 hangs for 30s, host 2 doesn't start for 30s

# Problem 3: Only 4 pings (line 19: -c 4)
# 4 pings = 4 packets total
# With 5% loss threshold, losing 1 packet = 25% (way higher!)
# Not granular enough

# Should:
# ping -c 4 -W 5000 (5 second deadline per host)
# Run pings in parallel, not serially
```

---

### Script: `check-packet-loss.sh`

**What it claims to do:**
```
"Check packet loss to a list of hosts
 (default: 5% warning, 10% critical)"
```

**What it actually checks:**
```bash
For each host:
  ping -c 4 -q <host> | grep -oP '\d+(?=% packet loss)'
  
  if loss >= 10% → CRITICAL
  elif loss >= 5% → WARNING
  else → OK
```

**Expected output (healthy):**
```
PING OK - All hosts within acceptable packet loss: host1 (0%) host2 (0%) host3 (0%)
Exit code: 0
```

**Expected output (problem):**
```
PING WARNING - 1 hosts exceeded warning packet loss: host2 (5% loss)
Exit code: 1
```

**What it MISSES:**

| Condition | Why it matters | Script catches? | Why not? |
|---|---|---|---|
| Intermittent packet loss (not consistent) | Spiky, might miss it in 4-ping sample | MAYBE | Only 4 pings, coarse granularity |
| Loss on one specific direction (TX or RX only) | Asymmetric routing, one direction broken | NO | ICMP ping tests both directions together |
| Buffering masking loss (temporary queues absorbing packets) | Loss is happening but kernel queue hides it | NO | ICMP can't see this |

**Bugs found:**

**Bug 2.12 (same as latency):** No deadline; uses GNU-only grep -oP
```bash
# Line 20:
LOSS_LINE=$(ping -c 4 -q "$HOST" | grep -oP '\d+(?=% packet loss)')

# Problem 1: Same as check-latency.sh
# No -W deadline, can hang for 30+ seconds per host

# Problem 2: grep -oP is GNU-specific
# BSD/macOS grep doesn't support -P flag
# Script fails on non-Linux systems (bug only if used on BSD)

# Problem 3: Only 4 pings (super coarse)
# 1 lost packet out of 4 = 25% loss
# 2 lost packets = 50% loss
# 5% and 10% thresholds are literally "0 or 1 or 2+ packets lost"
# No middle ground

# Should:
# ping -c 100 -W 5000 (100 pings, 5s deadline)
# Use POSIX grep instead of GNU-only -P flag
```

---

## Summary Table: All Scripts

| Script | Layer | What it checks | FALSE OK bugs? | Missing coverage? | Priority |
|---|---|---|---|---|---|
| check-pod-status.sh | K8s | Pod phase (Pending/Failed) | No | CrashLoopBackOff, container state, node conditions | P2 |
| check-pod-pending.sh | K8s | Pod age in Pending state | YES (bug 2.3, 2.4) | Truly unschedulable, old pending, admission rejections | P2 |
| check-pod-restarts.sh | K8s | Pod restart count + age | YES (bug 2.1) | Chronic restarts (total count) | P2 |
| check-gpu-status.sh | GPU | GPU util/mem/temp | No | PCIe link, thermal throttle, which GPU, Xid/ECC | P2 |
| check-gpu-memory.sh | GPU | GPU memory utilization | YES (bug 2.5) | Fragmentation, persistent zombies | P3 |
| check-gpu-temperature.sh | GPU | GPU temperature | No | Thermal throttle reason, which GPU | P2 |
| check-gpu-rowremaps.sh | GPU | GPU ECC memory errors | YES (bug 2.2) | Remap count trending, which GPU | P2 |
| check-gpu-nvlinkstatus.sh | GPU | NVLink link status | YES (bug 2.7, 2.8) | Degraded links (< full speed), flapping | P2 |
| check-gpu-xiderrors.sh | GPU | GPU Xid error log | YES (bug 2.8, 2.9) | Severity filtering, cumulative count | P2 |
| check-psu-status.sh | Infra | PSU status (IPMI) | YES (bug 2.11) | Vendor-specific sensor naming | P2 |
| check-latency.sh | Network | Host latency (ping RTT) | No | Intermittent loss, asymmetric routing, coarse granularity | P3 |
| check-packet-loss.sh | Network | Host packet loss | No | Intermittent loss, asymmetric, coarse granularity (4 pings) | P3 |
| sensu-teams-handler.sh | Alerting | Forward Sensu event to Teams | No | Hardcoded webhook URL in git, no retry | P1 |
| sensu-teams-handler-gpu-availability.sh | Alerting | Forward GPU check to Teams | No | Hardcoded webhook URL in git, no retry | P1 |

---

## Scoring: Script Reliability

**Category: FALSE OK (most dangerous)**
- Bug 2.1 (check-pod-restarts.sh): Always reports OK
- Bug 2.2 (check-gpu-rowremaps.sh): Mask errors from first GPU
- Bug 2.3, 2.4 (check-pod-pending.sh): Miss unschedulable and old pods
- Bug 2.7, 2.8 (check-gpu-nvlinkstatus.sh): Miss driver issues
- Bug 2.8, 2.9 (check-gpu-xiderrors.sh): Miss permission errors, stuck CRITICAL
- Bug 2.11 (check-psu-status.sh): Miss BMC failures

**Category: Accuracy issues (medium risk)**
- Bug 2.5 (check-gpu-memory.sh): Downgrade severity
- Bug 2.12 (check-latency.sh, check-packet-loss.sh): Can hang entire check
- Bug 2.13 (temperature thresholds): Conflicting alerts
- Bug 2.14 (no GPU index): Hard to debug

**Category: Coverage gaps (lower risk if bug-free, but these have bugs)**
- No node condition checks
- No GPU allocatable vs actual
- No Kubernetes events
- No workload-level health (Deployment replicas)
- No DaemonSet rollout checks
- No NIC/disk/SMART checks

---

## Next steps (before building new scripts)

1. **Fix the FALSE OK bugs** (2.1, 2.2, 2.3, 2.4, 2.7, 2.8, 2.9, 2.11) → requires patch PR
2. **Decide on webhook secrets** (rotate immediately, move to env/secret store)
3. **Audit binary blobs** (check-disk-usage, check-memory-usage → need source or replacement)
4. **Then build new scripts** for the gaps once old ones are reliable

---

*This report is a snapshot of the current state. It's meant to show what each script actually covers, what it misses, and what bugs prevent it from catching real problems.*
