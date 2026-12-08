#!/bin/bash
set -euo pipefail
cd /opt/pipeline-demo
id pipeline-demo >/dev/null 2>&1 || useradd --system --no-create-home --shell /sbin/nologin pipeline-demo
python3.11 -m venv /opt/pipeline-demo/.venv
/opt/pipeline-demo/.venv/bin/pip install -r requirements.txt
cat > /etc/systemd/system/pipeline-demo.service <<'UNIT'
[Unit]
Description=CI/CD demo FastAPI
After=network.target
[Service]
User=pipeline-demo
WorkingDirectory=/opt/pipeline-demo
ExecStart=/opt/pipeline-demo/.venv/bin/uvicorn app.main:app --host 127.0.0.1 --port 8000
Restart=on-failure
NoNewPrivileges=true
PrivateTmp=true
[Install]
WantedBy=multi-user.target
UNIT
systemctl daemon-reload
