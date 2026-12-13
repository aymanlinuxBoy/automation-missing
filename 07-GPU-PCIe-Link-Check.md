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
