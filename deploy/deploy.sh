#!/bin/bash
set -euo pipefail

# Locked-down container rollout script invoked by AWS SSM Document `ta-admin-<env>-deploy`.
# Serialized via flock so concurrent API + Web CI deploys never race or clobber image-tags.env.
APP_DIR="/opt/ta-admin"
AWS_REGION="${AWS_REGION:-ap-southeast-2}"
ENV="${ENV:-dev}"
ACCOUNT_ID="$(aws sts get-caller-identity --query Account --output text)"
ECR_REGISTRY="${ACCOUNT_ID}.dkr.ecr.${AWS_REGION}.amazonaws.com"
TAGS_FILE="${APP_DIR}/image-tags.env"

cd "${APP_DIR}"

# Serialize concurrent deploys (waits up to 180s if another deploy is in flight)
exec 200>"${APP_DIR}/.deploy.lock"
flock -w 180 200

# Read previously deployed tags so each service rolls independently and rollback knows the last good pair
PREV_API_TAG="latest"
PREV_WEB_TAG="latest"
if [ -f "${TAGS_FILE}" ]; then
  # shellcheck disable=SC1090
  source "${TAGS_FILE}"
  PREV_API_TAG="${CURRENT_API_TAG:-latest}"
  PREV_WEB_TAG="${CURRENT_WEB_TAG:-latest}"
fi

FINAL_API_TAG="${API_TAG:-${PREV_API_TAG}}"
FINAL_WEB_TAG="${WEB_TAG:-${PREV_WEB_TAG}}"

export AWS_REGION ENV
export ECR_API_IMAGE="${ECR_REGISTRY}/ta-admin-${ENV}-api:${FINAL_API_TAG}"
export ECR_WEB_IMAGE="${ECR_REGISTRY}/ta-admin-${ENV}-web:${FINAL_WEB_TAG}"

echo "Deploying env=${ENV} region=${AWS_REGION} api=${FINAL_API_TAG} web=${FINAL_WEB_TAG}"

# 1. Atomically fetch SSM parameters under /ta-admin/${ENV} into a root-only .env file
umask 077
tmp_env="$(mktemp "${APP_DIR}/.env.XXXXXX")"
trap 'rm -f "${tmp_env}"' EXIT

aws ssm get-parameters-by-path \
  --path "/ta-admin/${ENV}" \
  --with-decryption \
  --region "${AWS_REGION}" \
  --output json \
| jq -r '.Parameters[] | "\(.Name | split("/") | last)=\(.Value | gsub("[\r\n]"; ""))"' > "${tmp_env}"

mv "${tmp_env}" "${APP_DIR}/.env"
chmod 600 "${APP_DIR}/.env"
trap - EXIT

# 2. Authenticate Docker to private ECR using the EC2 IAM Role (zero static keys)
aws ecr get-login-password --region "${AWS_REGION}" \
  | docker login --username AWS --password-stdin "${ECR_REGISTRY}"

# 3. Pull new images, run RDS migrations (skipped for web-only deploys), and start containers
docker compose pull
if [ "${SKIP_MIGRATE:-false}" != "true" ]; then
  docker compose run --rm --no-deps api npm run prod:migrate
fi
docker compose up -d --remove-orphans

# 4. Wait until BOTH api and web report Docker status=healthy; rollback automatically on failure
wait_healthy() {
  local svc="$1"
  for _ in $(seq 1 25); do
    local cid status
    cid="$(docker compose ps -q "${svc}")"
    status="$(docker inspect --format '{{.State.Health.Status}}' "${cid}" 2>/dev/null || echo "starting")"
    if [ "${status}" = "healthy" ]; then
      return 0
    fi
    if [ "${status}" = "unhealthy" ]; then
      return 1
    fi
    sleep 3
  done
  return 1
}

if wait_healthy api && wait_healthy web; then
  cat <<EOF > "${TAGS_FILE}"
CURRENT_API_TAG="${FINAL_API_TAG}"
CURRENT_WEB_TAG="${FINAL_WEB_TAG}"
EOF
  echo "Deploy healthy! (api=${FINAL_API_TAG}, web=${FINAL_WEB_TAG})"
  docker compose ps
  exit 0
fi

echo "Health check failed! Recent container logs:" >&2
docker compose logs --tail=40 api web >&2

if [ "${FINAL_API_TAG}" != "${PREV_API_TAG}" ] || [ "${FINAL_WEB_TAG}" != "${PREV_WEB_TAG}" ]; then
  echo "Rolling back to api=${PREV_API_TAG} web=${PREV_WEB_TAG}..." >&2
  export ECR_API_IMAGE="${ECR_REGISTRY}/ta-admin-${ENV}-api:${PREV_API_TAG}"
  export ECR_WEB_IMAGE="${ECR_REGISTRY}/ta-admin-${ENV}-web:${PREV_WEB_TAG}"
  docker compose up -d --remove-orphans || true
fi
exit 1
