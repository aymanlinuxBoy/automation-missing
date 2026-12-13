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
