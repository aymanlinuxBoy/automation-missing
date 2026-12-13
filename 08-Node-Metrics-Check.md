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
