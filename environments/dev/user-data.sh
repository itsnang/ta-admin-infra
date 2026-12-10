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
  "https://github.com/docker/compose/releases/download/${DOCKER_COMPOSE_VERSION}/docker-compose-linux-aarch64" \
  -o /usr/local/lib/docker/cli-plugins/docker-compose
chmod +x /usr/local/lib/docker/cli-plugins/docker-compose

# Install pinned cloudflared (ARM64)
curl -fsSL --retry 3 \
  "https://github.com/cloudflare/cloudflared/releases/download/${CLOUDFLARED_VERSION}/cloudflared-linux-aarch64.rpm" \
  -o /tmp/cloudflared.rpm
dnf install -y /tmp/cloudflared.rpm
rm -f /tmp/cloudflared.rpm

# App folder for docker-compose.yml & runtime env
mkdir -p /opt/ta-admin
chown ec2-user:ec2-user /opt/ta-admin
chmod 775 /opt/ta-admin
