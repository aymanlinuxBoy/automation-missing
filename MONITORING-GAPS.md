# Monitoring Gap Inventory

Status: draft for discussion. Not yet reviewed with the devops engineer who owns
the originals. Nothing here has been built or deployed — this is the
collection/consolidation pass before any script work starts.

Each item has a rough priority:
- **P1** — directly implicated in, or capable of causing, a missed incident
- **P2** — real coverage/correctness gap, not yet known to have caused an incident
- **P3** — hygiene / process, lower urgency but compounds the others

---

## 1. Coverage gaps — conditions nothing currently watches

| # | Gap | Priority | Why it matters |
|---|---|---|---|
| 1.1 | No Kubernetes node condition check (`Ready`, `MemoryPressure`, `DiskPressure`, `PIDPressure`, `NetworkUnavailable`, cordon state) | **P1** | Confirmed cause of the node-NotReady incident. Nothing in the current script set looks at `kubectl get nodes` at all. |
| 1.2 | No dead-man's switch / agent keepalive confirmed | **P1** | If checks run as per-node agents, a dead node makes its own checks go silent, not CRITICAL. Need to confirm with the devops engineer whether Sensu keepalive is even configured. |
| 1.3 | No GPU-allocatable-vs-actual check (`kubectl` capacity vs `nvidia-smi -L` count) | P2 | Device plugin can silently under-report GPUs to the scheduler while hardware looks fine locally. |
| 1.4 | No Kubernetes Events check (Warning-type events) | P2 | `FailedScheduling`, `FailedMount`, `BackOff`, `Unhealthy` fire earlier than phase/condition changes — currently the earliest possible signal is unused. |
| 1.5 | No workload-level health (Deployment/StatefulSet desired vs available/ready replicas) | P2 | "No pods in namespace" (what `check-pod-status.sh` reports today) doesn't distinguish "nothing is supposed to run here" from "0 of 5 replicas are up." |
| 1.6 | No DaemonSet rollout check (device-plugin, dcgm-exporter, etc.) | P2 | A DaemonSet pod failing on one node kills GPU scheduling on that node with no dedicated signal. |
| 1.7 | No admission/quota visibility (ResourceQuota, LimitRange, webhook rejection) | P2 | Pods that are blocked before creation never show up as Pending — they just never exist, same symptom as "nothing to check." |
| 1.8 | No control-plane reachability check, distinct from "namespace not found" | P2 | Current error text conflates "namespace doesn't exist" with "API server unreachable" — misleading during the one scenario where it matters most. |
| 1.9 | No PVC/storage provisioning check | P2 | Stuck `Pending` PVCs block pod startup the same way scheduling failures do. |
| 1.10 | No container waiting-reason check (`CrashLoopBackOff`, `ImagePullBackOff`) | P2 | `check-pod-status.sh` only reads `.status.phase`; these reasons leave phase as `Running`. |
| 1.11 | No host CPU / RAM / disk space check | P2 | Only GPU and PSU are covered on the node side; a node filling its disk (image GC, container writable layers) triggers `DiskPressure` with no earlier warning. |
| 1.12 | No IB/RDMA/NIC link health check | P2 | Multi-node GPU training can stall from a network link issue with no single pod or GPU metric going bad. |
| 1.13 | No PCIe link width/speed or GPU clock-throttle-reason check | P2 | A GPU reseated into a lower PCIe lane, or thermally/power throttled, keeps running — util/mem/temp checks can all stay "OK" while throughput silently degrades. |
| 1.14 | No GPU driver/firmware version consistency check across the fleet | P2 | A partial driver upgrade leaves a mixed-version cluster; nothing flags the mismatch. |
| 1.15 | No kubelet certificate expiry check | P2 | Expired kubelet client certs are a known, common cause of a node silently going NotReady — directly relevant to this incident's category. |
| 1.16 | No GPU-operator component health check (driver/toolkit/device-plugin/mig-manager pods, separate from the hardware itself) | P2 | Operator component failure affects every GPU workload on a node without any GPU hardware actually being at fault. |
| 1.17 | No Job/CronJob failure check | P3 | Failed Job pods can be cleaned up by TTL before any periodic check runs, so a one-off failure is invisible after the fact. |

## 2. Correctness bugs in existing scripts — checks that exist but can silently report OK on a real problem

| # | Script | Bug | Effect |
|---|---|---|---|
| 2.1 | [check-pod-restarts.sh:36](check-pod-restarts.sh#L36) | `while read` loop runs in a subshell after a pipe; result variables never escape it | Always reports OK regardless of actual restarts |
| 2.2 | [check-gpu-rowremaps.sh:34-40](check-gpu-rowremaps.sh#L34-L40) | `error_found` reset to 0 on each clean GPU, overwriting an earlier bad result | A failing GPU is masked if a later GPU in the loop is clean |
| 2.3 | [check-pod-pending.sh:20](check-pod-pending.sh#L20) | Filters on `status.startTime != null`, which excludes truly unscheduled pods | The exact "stuck Pending, unschedulable" case is filtered out before it's counted |
| 2.4 | [check-pod-pending.sh:28-29](check-pod-pending.sh#L28-L29) | Age buckets capped at ≤300s, no "older" bucket | A pod pending for an hour is invisible |
| 2.5 | [check-gpu-memory.sh:21-29](check-gpu-memory.sh#L21-L29) | `exit_code` overwritten per GPU instead of tracked as a max | A CRITICAL GPU's status can be downgraded to WARNING by a later, less-bad GPU in the loop |
| 2.6 | [check-gpu-nvlinkstatus.sh:7](check-gpu-nvlinkstatus.sh#L7) | No `command -v nvidia-smi` guard | Missing/unresponsive driver reports as "all NVLinks OK" |
| 2.7 | [check-gpu-nvlinkstatus.sh:28](check-gpu-nvlinkstatus.sh#L28) | Matches a literal driver-output string that can change across versions | A driver upgrade can silently break detection |
| 2.8 | [check-gpu-xiderrors.sh:7](check-gpu-xiderrors.sh#L7) | `sudo dmesg` with no exit-code check | Permission failure reports as "no Xid errors" |
| 2.9 | [check-gpu-xiderrors.sh:7](check-gpu-xiderrors.sh#L7) | Counts all Xid lines since boot, never resets, no severity filtering | Either stuck CRITICAL forever on a stale error, or alert fatigue, and no fatal-vs-benign distinction |
| 2.10 | [check-psu-status.sh:3](check-psu-status.sh#L3) | No exit-code check on `ipmitool`; vendor-specific sensor name | Tool failure or wrong hardware vendor both report "All PSUs OK" |
| 2.11 | [check-latency.sh](check-latency.sh) / [check-packet-loss.sh](check-packet-loss.sh) | No ping deadline, serial per-host execution, GNU-only `grep -P` | Can hang long enough to time out the check itself; coarse 25%-per-packet loss resolution |
| 2.12 | [check-pod-status.sh:32](check-pod-status.sh#L32) | Only checks `.status.phase`, not container waiting-reason | Misses CrashLoopBackOff / ImagePullBackOff (see 1.10) |
| 2.13 | [check-gpu-temperature.sh](check-gpu-temperature.sh) vs [check-gpu-status.sh](check-gpu-status.sh) | Duplicate temperature logic with different, inconsistent thresholds (70/90 vs 85) | Two sources of truth that disagree with each other |
| 2.14 | [check-gpu-temperature.sh](check-gpu-temperature.sh) | No GPU index carried into the alert text | On-call can't tell which physical GPU without re-running `nvidia-smi` manually |

## 3. Alerting / pipeline gaps

| # | Gap | Priority |
|---|---|---|
| 3.1 | Teams webhook URLs hardcoded in git ([sensu-teams-handler.sh:7](sensu-teams-handler.sh#L7), [sensu-teams-handler-gpu-availability.sh:7](sensu-teams-handler-gpu-availability.sh#L7)) | **P1 — rotate regardless of outcome of this review** |
| 3.2 | No retry/fallback if the Teams/Slack webhook call itself fails (`set -e` just exits) | P2 |
| 3.3 | Only a Slack pipeline YAML exists ([slack-pipeline-backup.yaml](slack-pipeline-backup.yaml)); no Teams pipeline definition in the repo despite two Teams handler scripts | P2 — may just mean it lives in his config, needs confirming |
| 3.4 | Custom event filters (`is_incident`, `not_silenced`, `state_change_only`, `after_10_failures`) referenced but not defined in this repo | P2 — can't fully audit alert behavior (e.g. whether recoveries notify) without seeing them |
| 3.5 | No alert grouping/dedup by node — a bad node can fire pod, restart, and GPU alerts separately instead of one correlated alert | P3 |
| 3.6 | No severity/threshold consistency across scripts (see 2.13); no shared config | P3 |

## 4. Process / hygiene gaps

| # | Gap | Priority |
|---|---|---|
| 4.1 | `check-disk-usage` and `check-memory-usage` are committed as compiled ELF binaries with no source in the repo | P2 — unauditable; need source or replace |
| 4.2 | `KUBECONFIG=kubeconfig.yaml` hardcoded as a relative path in multiple scripts | P2 — breaks depending on working directory the check runs from |
| 4.3 | No test harness / stubbed `kubectl`/`nvidia-smi`/`ipmitool` fixtures | P2 — the bugs in section 2 would have been caught by basic fixture tests |
| 4.4 | README is empty | P3 — no documented mapping of check → threshold → owner → runbook |
| 4.5 | No suppression/maintenance-window handling | P3 |
| 4.6 | Inconsistent exit-code conventions in a couple of scripts (worth double-checking against his conventions, not just ours) | P3 |

## 5. Open questions for the devops engineer (architecture, not code)

These decide how big items 1.1/1.2 actually are before anyone writes a script:

1. Do his checks run as per-node Sensu agents, or from a central poller against the API server?
2. Is Sensu agent keepalive configured, and does it page anyone, or just log?
3. Does a node-status check already exist somewhere outside this repo?
4. What are the cluster's `node-monitor-grace-period` / `pod-eviction-timeout` settings — this sets how much of the delay in the incident was Kubernetes' own default behavior vs. a genuinely missing check.
5. Who owns the Sensu pipeline/entity/subscription config, so any new check lands in the same deployment path as his existing ones rather than a second parallel system.
6. Are the GPU/PSU checks run locally on each node or remotely via SSH — this changes whether bugs 2.6/2.8/2.10 (missing-tool-reports-OK) are a daily risk or a rare one.

---

*Next step (per your direction): review this list together, confirm/correct priorities and the open questions in section 5, then decide which items become new scripts vs. config/architecture fixes vs. "not actually a gap, already handled elsewhere."*
