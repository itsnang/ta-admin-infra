#!/bin/bash
set -euo pipefail

# Runs on EC2 (via SSM or manually) to sync config from SSM, migrate RDS, and roll out containers.
APP_DIR="/opt/ta-admin"
AWS_REGION="${AWS_REGION:-ap-southeast-2}"
ENV="${ENV:-dev}"
ACCOUNT_ID="$(aws sts get-caller-identity --query Account --output text)"
ECR_REGISTRY="${ACCOUNT_ID}.dkr.ecr.${AWS_REGION}.amazonaws.com"
IMAGE_TAG="${IMAGE_TAG:-latest}"

export AWS_REGION ENV
export ECR_API_IMAGE="${ECR_REGISTRY}/ta-admin-${ENV}-api:${IMAGE_TAG}"
export ECR_WEB_IMAGE="${ECR_REGISTRY}/ta-admin-${ENV}-web:${IMAGE_TAG}"

cd "${APP_DIR}"

# 1. Fetch all SSM parameters under /ta-admin/${ENV} into a root/owner-only .env file
umask 077
tmp_env="$(mktemp "${APP_DIR}/.env.XXXXXX")"
trap 'rm -f "${tmp_env}"' EXIT

aws ssm get-parameters-by-path \
  --path "/ta-admin/${ENV}" \
  --with-decryption \
  --region "${AWS_REGION}" \
  --output json \
| jq -r '.Parameters[] | "\(.Name | split("/") | last)=\(.Value)"' > "${tmp_env}"

mv "${tmp_env}" "${APP_DIR}/.env"
chmod 600 "${APP_DIR}/.env"
trap - EXIT

# 2. Authenticate Docker to private ECR using the EC2 IAM Role (zero static keys)
aws ecr get-login-password --region "${AWS_REGION}" \
  | docker login --username AWS --password-stdin "${ECR_REGISTRY}"

# 3. Pull new images, run RDS migrations, and start/recreate containers
docker compose pull
docker compose run --rm --no-deps api npm run prod:migrate
docker compose up -d --remove-orphans

# 4. Verify API health from inside the Docker network
for i in $(seq 1 20); do
  if docker compose exec -T api node -e "fetch('http://127.0.0.1:3000/api/v1/health').then(r => process.exit(r.ok ? 0 : 1)).catch(() => process.exit(1))"; then
    echo "API healthy!"
    docker compose ps
    exit 0
  fi
  sleep 2
done

echo "API failed health check; recent logs:"
docker compose logs --tail=50 api
exit 1
