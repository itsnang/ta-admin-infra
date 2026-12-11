#!/bin/bash
set -euxo pipefail

DOCKER_COMPOSE_VERSION="v2.32.4"
CLOUDFLARED_VERSION="2025.2.1"

# Idempotent 2 GB swapfile using dd (fallocate fails with swapon EINVAL on AL2023 XFS)
if [ ! -f /swapfile ]; then
  dd if=/dev/zero of=/swapfile bs=1M count=2048 status=none
  chmod 600 /swapfile
  mkswap /swapfile
  swapon /swapfile
  grep -q '^/swapfile ' /etc/fstab || echo '/swapfile none swap sw 0 0' >> /etc/fstab
fi

# Install Docker + jq (aws CLI & SSM Agent are pre-installed on Amazon Linux 2023)
dnf update -y
dnf install -y docker jq
systemctl enable --now docker
usermod -aG docker ec2-user

# Install pinned Docker Compose v2 plugin (ARM64) with strict fail-on-error
mkdir -p /usr/local/lib/docker/cli-plugins
curl -fsSL --retry 3 \
  "https://github.com/docker/compose/releases/download/$${DOCKER_COMPOSE_VERSION}/docker-compose-linux-aarch64" \
  -o /usr/local/lib/docker/cli-plugins/docker-compose
chmod +x /usr/local/lib/docker/cli-plugins/docker-compose

# Install pinned cloudflared (ARM64)
curl -fsSL --retry 3 \
  "https://github.com/cloudflare/cloudflared/releases/download/$${CLOUDFLARED_VERSION}/cloudflared-linux-aarch64.rpm" \
  -o /tmp/cloudflared.rpm
dnf install -y /tmp/cloudflared.rpm
rm -f /tmp/cloudflared.rpm

# Bootstrap /opt/ta-admin with docker-compose.yml & deploy.sh so fresh EC2 is CI-ready immediately
mkdir -p /opt/ta-admin
echo "${compose_b64}" | base64 -d > /opt/ta-admin/docker-compose.yml
echo "${deploy_b64}"  | base64 -d > /opt/ta-admin/deploy.sh
chmod 644 /opt/ta-admin/docker-compose.yml
chmod 755 /opt/ta-admin/deploy.sh
chown -R root:root /opt/ta-admin

# Enable Cloudflare Quick Tunnel systemd unit (for dev; replace with named tunnel token in prod)
CF_BIN="$(command -v cloudflared)"
cat <<EOF > /etc/systemd/system/cloudflared-quick.service
[Unit]
Description=Cloudflare Quick Tunnel (dev)
After=network-online.target docker.service
Wants=network-online.target

[Service]
ExecStart=$${CF_BIN} tunnel --no-autoupdate --url http://127.0.0.1:3000
Restart=always
RestartSec=5

[Install]
WantedBy=multi-user.target
EOF
systemctl daemon-reload
systemctl enable --now cloudflared-quick
