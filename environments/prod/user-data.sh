#!/bin/bash
set -euxo pipefail

DOCKER_COMPOSE_VERSION="v2.32.4"
CLOUDFLARED_VERSION="2025.2.1"

# Idempotent 2 GB swapfile (safety cushion for traffic bursts / migrations)
if [ ! -f /swapfile ]; then
  dd if=/dev/zero of=/swapfile bs=1M count=2048 status=none
  chmod 600 /swapfile
  mkswap /swapfile
  swapon /swapfile
  grep -q '^/swapfile ' /etc/fstab || echo '/swapfile none swap sw 0 0' >> /etc/fstab
fi

dnf update -y
dnf install -y docker jq
systemctl enable --now docker
usermod -aG docker ec2-user

mkdir -p /usr/local/lib/docker/cli-plugins
curl -fsSL --retry 3 \
  "https://github.com/docker/compose/releases/download/$${DOCKER_COMPOSE_VERSION}/docker-compose-linux-aarch64" \
  -o /usr/local/lib/docker/cli-plugins/docker-compose
chmod +x /usr/local/lib/docker/cli-plugins/docker-compose

curl -fsSL --retry 3 \
  "https://github.com/cloudflare/cloudflared/releases/download/$${CLOUDFLARED_VERSION}/cloudflared-linux-aarch64.rpm" \
  -o /tmp/cloudflared.rpm
dnf install -y /tmp/cloudflared.rpm
rm -f /tmp/cloudflared.rpm

# Bootstrap /opt/ta-admin so fresh prod EC2 is CI-ready immediately
mkdir -p /opt/ta-admin
echo "${compose_b64}" | base64 -d > /opt/ta-admin/docker-compose.yml
echo "${deploy_b64}"  | base64 -d > /opt/ta-admin/deploy.sh
chmod 644 /opt/ta-admin/docker-compose.yml
chmod 755 /opt/ta-admin/deploy.sh
chown -R root:root /opt/ta-admin

# Named Cloudflare Tunnel launcher: reads token from infra-only SSM path (never enters app .env or Terraform state)
cat <<'LAUNCHER' > /usr/local/bin/start-cloudflared-prod.sh
#!/bin/bash
set -euo pipefail
TOKEN="$(aws ssm get-parameter \
  --name "/ta-admin-infra/${env}/CLOUDFLARE_TUNNEL_TOKEN" \
  --with-decryption \
  --region "${aws_region}" \
  --query "Parameter.Value" \
  --output text 2>/dev/null || true)"

if [ -z "$TOKEN" ]; then
  echo "Waiting for SSM parameter /ta-admin-infra/${env}/CLOUDFLARE_TUNNEL_TOKEN ..." >&2
  exit 1
fi

exec "$(command -v cloudflared)" tunnel --no-autoupdate run --token "$TOKEN"
LAUNCHER
chmod 755 /usr/local/bin/start-cloudflared-prod.sh

cat <<EOF > /etc/systemd/system/cloudflared-prod.service
[Unit]
Description=Cloudflare Named Tunnel (${env})
After=network-online.target docker.service
Wants=network-online.target

[Service]
ExecStart=/usr/local/bin/start-cloudflared-prod.sh
Restart=always
RestartSec=30

[Install]
WantedBy=multi-user.target
EOF

systemctl daemon-reload
systemctl enable --now cloudflared-prod
