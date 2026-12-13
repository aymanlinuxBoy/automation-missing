# 5. API Server Health Check (Connectivity & Responsiveness)

## Command with Query

**Check if API server is responding:**
```bash
kubectl cluster-info
# Returns cluster API server endpoint
```

**Simple ping - API server reachability:**
```bash
kubectl get nodes --no-headers
# If this times out or fails, API server is unreachable
```

**Check API server response time:**
```bash
time kubectl get nodes -o json | jq '.items | length'
# Measures latency - should be <1 second normally
```

**Get API server health probe:**
```bash
kubectl get --raw /healthz
# Returns "ok" if API server is healthy
```

**Get detailed health status:**
```bash
kubectl get --raw /healthz/verbose
# Returns detailed component status
```

**Check API server logs (if running in cluster):**
```bash
kubectl logs -n kube-system -l component=kube-apiserver --tail=50
# Look for errors, panics, or slowness patterns
```

**Combined health check script:**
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

**Healthy output (API server responding normally):**
```bash
$ kubectl cluster-info
Kubernetes control plane is running at https://10.0.0.1:6443
CoreDNS is running at https://10.0.0.1:6443/api/v1/namespaces/kube-system/services/coredns:dns/proxy

$ kubectl get nodes --no-headers
vmi3565262   Ready    worker   45d   v1.28.4
vmi3565263   Ready    worker   45d   v1.28.4
vmi3565264   Ready    worker   45d   v1.28.4

$ kubectl get --raw /healthz
ok

$ time kubectl get nodes -o json | jq '.items | length'
3
real    0m0.456s

✅ Status: API server HEALTHY
- Reachable: Yes
- Responding: Yes
- Latency: <500ms
- Health check: PASS
```

**Problem output #1 (API server unreachable - timeout):**
```bash
$ kubectl cluster-info
error: Unable to connect to the server: dial tcp 10.0.0.1:6443: i/o timeout

$ kubectl get nodes
Unable to connect to the server: i/o timeout

$ kubectl get --raw /healthz
error: unable to connect to the server: i/o timeout

❌ Status: API SERVER UNREACHABLE
- Root cause: Network connectivity issue OR API server down
- Impact: All kubectl commands fail, pods can't be scheduled
- Timeline: ALL cluster operations blocked immediately
```

**Problem output #2 (API server slow - high latency):**
```bash
$ time kubectl get nodes -o json | jq '.items | length'
3
real    0m12.342s

$ kubectl get --raw /healthz
ok
# (but took 10+ seconds to respond)

⚠️ Status: API SERVER SLOW/OVERLOADED
- Reachable: Yes ✅
- Responding: Yes ✅
- Latency: 12.3 SECONDS ❌ (should be <1s)
- Health check: PASS (but slow)
- Root cause: API server under high load, etcd slow, or network congestion
- Impact: Pods take longer to schedule, debugging slow, pod eviction delayed
```

**Problem output #3 (API server partial health failure):**
```bash
$ kubectl get --raw /healthz/verbose
etcd ok
scheduler failed: reason unknown
kubecontroller ok
[-]server is unhealthy: failed=1

$ kubectl get nodes
# Commands may work but intermittently fail

⚠️ Status: API SERVER PARTIALLY UNHEALTHY
- Reachable: Yes ✅
- Responding: Sometimes ✅/❌
- Health check: PARTIAL FAILURE (1/3 components down)
- Root cause: Scheduler component crashed, etcd lagging, control-plane node issues
- Impact: Pods may not get scheduled, existing pods not evicted properly
```

**Problem output #4 (Kubeconfig invalid / auth failure):**
```bash
$ kubectl cluster-info
error: Unable to connect to the server: 
  x509: certificate has expired

$ kubectl get nodes
error: Unable to connect to the server: 
  InvalidToken: statuses.status.authentication.k8s.io ...

❌ Status: AUTH/CERT FAILURE
- API server: Reachable ✅ (but rejecting requests)
- Root cause: Kubeconfig expired, certificate invalid, or token revoked
- Impact: kubectl commands fail, automation scripts can't authenticate
```

## Risk

If NOT monitored, the following risks are undetected:

- **API server down but unknown** → All kubectl commands fail silently, users think cluster is broken, diagnosis delayed
- **API server slow** → Pods take 10+ seconds to schedule (normal is <1s), users see "cluster is slow", root cause masked
- **Partial component failure** → Scheduler down but API server responding, pods not scheduling but no alert
- **Network partition** → Some nodes can reach API server, some can't (split-brain), cluster inconsistent
- **Etcd slowdown** → API server healthy but etcd lagging, all commands slow (need to know WHERE the slowdown is)
- **Certificate expiration** → Kubeconfig expires, automation breaks suddenly, no warning beforehand
- **Connection exhaustion** → API server hits connection limits, starts rejecting requests, appears "slow" then "down"
- **Impact cascades** → If API server is unreachable, device-plugin can't register GPUs, pods can't be scheduled, monitoring goes blind

## Understanding: When API Server Fails

```
API Server is the GATEWAY to everything:

Device-plugin → Needs API server to register GPUs
Kubelet → Needs API server to report node status
Scheduler → Needs API server to watch pods and assign nodes
etcd → Stores all cluster state
Controllers → Need API server to manage resources

If API server is down:
├─ Kubelet can't report node status → Nodes go NotReady
├─ Device-plugin can't register GPUs → GPU capacity shows 0
├─ Scheduler can't assign pods → All new pods stuck Pending
├─ Existing pods continue running (until eviction timeout 5min)
└─ Monitoring goes BLIND → Can't query cluster state
```

## Visual Illustration

```
HEALTHY STATE (API Server Working):

User/Monitoring → kubectl/API calls
                      ↓
                  ┌─────────────────────────┐
                  │   API Server (port 6443) │
                  │   ✅ Responding         │
                  │   ✅ <1s latency        │
                  │   ✅ All components OK  │
                  └────────────┬────────────┘
                               ↓
                    ┌──────────────────────┐
                    │  etcd (backend store)│
                    │  ✅ Responding       │
                    └──────────────────────┘

Result: Everything works
├─ kubectl commands: 100-500ms ✅
├─ Pod scheduling: <1 second ✅
├─ Monitoring queries: <500ms ✅
└─ Automation: Running normally ✅


BROKEN STATE (API Server Down):

User/Monitoring → kubectl/API calls
                      ↓
                  ┌─────────────────────────┐
                  │   API Server (port 6443) │
                  │   ❌ NOT RESPONDING     │
                  │   ❌ Timeout            │
                  │   ❌ Unreachable        │
                  └─────────────────────────┘

Result: Cluster goes BLIND
├─ kubectl commands: TIMEOUT ❌
├─ Pod scheduling: STUCK ❌
├─ Monitoring queries: FAIL ❌
├─ Automation: BROKEN ❌
└─ Existing pods: Still running (until 5 min eviction)


SLOW STATE (API Server Overloaded):

User/Monitoring → kubectl/API calls
                      ↓
                  ┌─────────────────────────┐
                  │   API Server (port 6443) │
                  │   ✅ Responding         │
                  │   ⚠️ SLOW (10+ seconds) │
                  │   ⚠️ High load          │
                  └────────────┬────────────┘
                               ↓
                  ┌──────────────────────┐
                  │  etcd (backend store)│
                  │  ⚠️ Lagging (slow)   │
                  └──────────────────────┘

Result: Everything works, but SLOW
├─ kubectl commands: 10-15s (should be <1s) ⚠️
├─ Pod scheduling: 5-10s (should be <1s) ⚠️
├─ Monitoring queries: 8-12s (should be <500ms) ⚠️
└─ Automation: Running slowly, may timeout ⚠️


STATE: API SERVER PARTIALLY FAILED

User/Monitoring → kubectl/API calls
                      ↓
                  ┌─────────────────────────┐
                  │   API Server            │
                  │   ✅ Main server OK     │
                  │   ❌ Scheduler DOWN     │
                  │   ✅ Other components   │
                  └────────────┬────────────┘
                               ↓
                  ┌──────────────────────┐
                  │  etcd                │
                  │  ✅ Working           │
                  └──────────────────────┘

Result: Some operations work, some fail
├─ kubectl commands: 50% success ⚠️
├─ Pod scheduling: BROKEN (scheduler down) ❌
├─ Monitoring queries: Working ✅
├─ Existing pods: Continue running ✅
└─ New pods: Stuck Pending ❌
```

## Gap Covered

### Gap 1.8: No API Server Health Monitoring

**Current situation:**
- When API server is slow or down, users blame "cluster" broadly
- No distinction between API server problem vs other issues
- Diagnosis requires manual investigation (try kubectl, check logs)
- Slow API server misdiagnosed as "slow cluster" or "slow monitoring"
- Partial failures (e.g., scheduler down but API responding) are invisible

**What this fills:**
- Direct API server reachability check (can you reach it?)
- Responsiveness check (does it answer queries?)
- Latency measurement (how slow is it?)
- Health endpoint monitoring (what components are failing?)
- Distinguishes:
  - API server unreachable (network/down)
  - API server slow (overloaded/etcd lagging)
  - API server partial failure (some components down)
  - Kubeconfig/auth issues (certificate expired)

**Detection capability:**
```bash
# This check catches:
1. API server completely down: Timeout on all commands ❌
2. API server slow: Commands work but take 10+ seconds ⚠️
3. Component partial failure: Scheduler/controller down, but API responding ⚠️
4. Auth/cert issues: Commands rejected with auth errors ❌
5. etcd lagging: API server responds but queries take 20s+ ⚠️

# Alert triggers when:
├─ Latency > 5 seconds (warning)
├─ Latency > 10 seconds (critical)
├─ Any timeout error (critical)
├─ Health check returns partial failure (warning)
└─ Authentication fails (critical)
```

**Impact when fixed:**
- Operators immediately know if cluster is "down" vs "slow" vs "having component failures"
- Root cause identified: API server vs etcd vs network vs auth
- Prevents cascading failures: API server down → all dependent systems fail
- **Priority: P1** (critical - API server is the foundation of everything else)

**Example incident response:**

```
Symptom: "Cluster is slow, pods aren't scheduling"

WITHOUT API Server Check:
- Troubleshoot pod scheduler (slow)
- Troubleshoot etcd (slow)
- Troubleshoot network (slow)
- 30+ minutes of blind debugging ❌

WITH API Server Check:
Step 1: Check API server latency → 15 seconds ⚠️
Step 2: Check etcd health → etcd responding slowly
Step 3: Check etcd storage → Disk I/O high
Step 4: Root cause found in 5 minutes ✅
Step 5: Action: Increase etcd storage I/O or compact etcd
```
