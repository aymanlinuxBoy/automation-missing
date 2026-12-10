#!/bin/bash

HOSTS_CSV=$1
WARN_LOSS=5   # Warning if packet loss >= 5%
CRIT_LOSS=10   # Critical if packet loss >= 10%

if [ -z "$HOSTS_CSV" ]; then
  echo "Usage: $0 <host1,host2,host3,...>"
  exit 3
fi

IFS=',' read -ra HOSTS <<< "$HOSTS_CSV"

critical_hosts=()
warning_hosts=()
ok_hosts=()

for HOST in "${HOSTS[@]}"; do
  # Run 4 pings and get the packet loss percentage
  LOSS_LINE=$(ping -c 4 -q "$HOST" | grep -oP '\d+(?=% packet loss)')
  
  if [ -z "$LOSS_LINE" ]; then
    critical_hosts+=("$HOST (no response)")
    continue
  fi

  LOSS_PCT=$LOSS_LINE

if [ "$LOSS_PCT" -ge "$CRIT_LOSS" ]; then
    critical_hosts+=("$HOST (${LOSS_PCT}% loss)")
  elif [ "$LOSS_PCT" -ge "$WARN_LOSS" ]; then
    warning_hosts+=("$HOST (${LOSS_PCT}% loss)")
  else
    ok_hosts+=("$HOST (${LOSS_PCT}% loss)")
  fi
done

if [ "${#critical_hosts[@]}" -gt 0 ]; then
  echo "PING CRITICAL - ${#critical_hosts[@]} hosts exceeded critical packet loss: ${critical_hosts[*]}"
  exit 2
elif [ "${#warning_hosts[@]}" -gt 0 ]; then
  echo "PING WARNING - ${#warning_hosts[@]} hosts exceeded warning packet loss: ${warning_hosts[*]}"
  exit 1
else
  echo "PING OK - All hosts within acceptable packet loss: ${ok_hosts[*]}"
  exit 0
fi
