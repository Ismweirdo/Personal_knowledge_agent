#!/usr/bin/env bash
# Install separately on the host as a forced SSH command. Never evaluate caller input.
set -euo pipefail
umask 077
export PATH=/usr/local/bin:/usr/bin:/bin
pattern='^deploy ([a-f0-9]{40}) (sha256:[a-f0-9]{64}) (sha256:[a-f0-9]{64})$'
[[ ${SSH_ORIGINAL_COMMAND:-} =~ $pattern ]] || exit 64
revision=${BASH_REMATCH[1]}
repo=ghcr.io/ismweirdo/personal_knowledge_agent
backend="$repo/backend@${BASH_REMATCH[2]}"
frontend="$repo/frontend@${BASH_REMATCH[3]}"
state="$HOME/.laylight"
cd /opt/apps/Personal_knowledge_agent/deploy
exec 9>"$state/deploy.lock"
flock -n 9 || exit 75
DOCKER_CONFIG=$(mktemp -d)
export DOCKER_CONFIG
compose=(docker compose -p deploy -f docker-compose.yml)
site=https://www.laylight.asia
armed=0
activate() {
  docker tag "$1" deploy-backend:latest || return 1
  docker tag "$2" deploy-frontend:latest || return 1
  "${compose[@]}" up -d --no-build --pull never --no-deps --wait --wait-timeout 100 backend frontend || return 1
  docker exec deploy-nginx-1 nginx -s reload || return 1
  [[ $(docker inspect -f '{{.Image}}' deploy-backend-1) == "$1" ]] || return 1
  [[ $(docker inspect -f '{{.Image}}' deploy-frontend-1) == "$2" ]] || return 1
}
healthy() {
  curl -fsS --max-time 6 "$site/" -o /dev/null &&
  curl -fsS --max-time 6 "$site/health/ready" | python3 -c 'import json,sys; d=json.load(sys.stdin); sys.exit(not (d.get("status") == "ready" and all(d.get("checks", {}).get(k) == "up" for k in ("database","redis"))))'
}
# Called by the EXIT trap below.
# shellcheck disable=SC2329
finish() {
  code=$?
  trap - EXIT INT TERM HUP
  if (( armed )); then
    echo "Release failed, restoring previous images" >&2
    if activate "$old_b" "$old_f" && curl -fsS --retry 5 --retry-all-errors --max-time 8 "$site/health/ready" -o /dev/null; then
      echo "Restored previous images" >&2
    else
      echo "URGENT: verify rollback manually" >&2
    fi
    code=1
  fi
  rm -rf -- "$DOCKER_CONFIG"
  exit "$code"
}
trap finish EXIT
trap 'exit 1' INT TERM HUP
old_b=$(docker inspect -f '{{.Image}}' deploy-backend-1)
old_f=$(docker inspect -f '{{.Image}}' deploy-frontend-1)
healthy
[[ $(df -Pk . | awk 'NR==2 {print $4}') -gt 2097152 ]]
docker login ghcr.io -u ismweirdo --password-stdin
for ref in "$backend" "$frontend"; do
  timeout 480 docker pull "$ref"
  test "$(docker inspect -f '{{index .Config.Labels "org.opencontainers.image.revision"}}' "$ref")" = "$revision"
done
docker logout ghcr.io
new_b=$(docker inspect -f '{{.Id}}' "$backend")
new_f=$(docker inspect -f '{{.Id}}' "$frontend")
current=$(docker exec deploy-backend-1 alembic current | awk 'NF {print $1}')
head=$(docker run --rm --network none "$new_b" alembic heads | awk 'NF {print $1}')
[[ $head =~ ^[a-zA-Z0-9_]+$ && $head == "$current" ]] || { echo "Database migration required"; exit 1; }
if [[ "$old_b:$old_f" != "$new_b:$new_f" ]]; then
  docker tag "$old_b" laylight-backend:previous
  docker tag "$old_f" laylight-frontend:previous
  printf '%s %s\n' "$old_b" "$old_f" > "$state/previous"
  armed=1
  activate "$new_b" "$new_f"
fi
for _ in {1..8}; do
  if healthy && [[ $(curl -fsS --max-time 6 "$site/revision.txt?$revision") == "$revision" ]]; then
    printf '%s\n' "$revision" > "$state/current"
    armed=0
    echo "Verified $revision"
    exit 0
  fi
  sleep 3
done
exit 1
