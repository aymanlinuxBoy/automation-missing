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
