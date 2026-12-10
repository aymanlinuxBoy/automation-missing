#!/bin/bash

status=$( /usr/bin/ipmitool sdr | grep PS._Status | grep -v " ok$" )

if [[ -z $status ]] ; then
  echo "All PSUs OK"
  exit 0
else
  echo "PSU not OK: $status"
  exit 2
fi
