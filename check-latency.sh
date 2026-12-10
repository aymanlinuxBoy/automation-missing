#!/bin/bash

HOSTS_CSV=$1
WARN_LATENCY=100
CRIT_LATENCY=200

if [ -z "$HOSTS_CSV" ]; then
  echo "Usage: $0 <host1,host2,host3,...>"
  exit 3
fi

IFS=',' read -ra HOSTS <<< "$HOSTS_CSV"

critical_hosts=()
warning_hosts=()
ok_hosts=()

for HOST in "${HOSTS[@]}"; do
  LATENCY=$(ping -c 4 -q "$HOST" | awk -F'/' '/^rtt/ { print $5 }')

  if [ -z "$LATENCY" ]; then
    critical_hosts+=("$HOST (no response)")
    continue
  fi

  LAT_MS=$(printf "%.0f" "$LATENCY")

  if [ "$LAT_MS" -ge "$CRIT_LATENCY" ]; then
    critical_hosts+=("$HOST (${LAT_MS}ms)")
  elif [ "$LAT_MS" -ge "$WARN_LATENCY" ]; then
    warning_hosts+=("$HOST (${LAT_MS}ms)")
  else
    ok_hosts+=("$HOST (${LAT_MS}ms)")
  fi
done

if [ "${#critical_hosts[@]}" -gt 0 ]; then
  echo "PING CRITICAL - ${#critical_hosts[@]} hosts exceeded critical threshold: ${critical_hosts[*]}"
  exit 2
elif [ "${#warning_hosts[@]}" -gt 0 ]; then
  echo "PING WARNING - ${#warning_hosts[@]} hosts exceeded warning threshold: ${warning_hosts[*]}"
  exit 1
else
  echo "PING OK - All hosts within threshold: ${ok_hosts[*]}"
  exit 0
fi
