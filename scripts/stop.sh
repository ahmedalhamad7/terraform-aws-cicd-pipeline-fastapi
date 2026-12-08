#!/bin/bash
set -euo pipefail
if systemctl cat pipeline-demo.service >/dev/null 2>&1; then
  systemctl stop pipeline-demo
fi
