#!/bin/bash
set -euo pipefail
for i in $(seq 1 20); do
  if systemctl is-active --quiet pipeline-demo && curl -fsS http://127.0.0.1:8000/health | python3.11 -c 'import json,sys; assert json.load(sys.stdin)=={"status":"healthy"}'; then
    exit 0
  fi
  sleep 3
done
exit 1
