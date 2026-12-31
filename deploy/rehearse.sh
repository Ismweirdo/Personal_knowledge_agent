#!/usr/bin/env bash
set -euo pipefail
[[ ${GITHUB_ACTIONS:-} == true && ${GITHUB_RUN_ID:-} =~ ^[0-9]+$ && ${GITHUB_RUN_ATTEMPT:-} =~ ^[0-9]+$ ]]
cd "$(dirname "$0")"
export CI_DB_PASSWORD CI_JWT CI_ADMIN_PASSWORD
CI_DB_PASSWORD=$(openssl rand -hex 20)
CI_JWT=$(openssl rand -hex 32)
CI_ADMIN_PASSWORD=$(openssl rand -hex 20)
for value in "$CI_DB_PASSWORD" "$CI_JWT" "$CI_ADMIN_PASSWORD"; do
  echo "::add-mask::$value"
done
dc=(docker compose --env-file /dev/null -p "rehearse-$GITHUB_RUN_ID-$GITHUB_RUN_ATTEMPT" -f compose.rehearsal.yml)
# shellcheck disable=SC2329
cleanup() {
  result=$?
  trap - EXIT
  if (( result )); then
    "${dc[@]}" ps -a || true
    echo "Failed during: $phase" >> "$GITHUB_STEP_SUMMARY"
  fi
  "${dc[@]}" down -v --remove-orphans || result=1
  exit "$result"
}
phase=setup
trap cleanup EXIT
echo '### Production-mode rehearsal (isolated)' >> "$GITHUB_STEP_SUMMARY"
"${dc[@]}" up -d --wait --wait-timeout 75 postgres redis
phase=migrations
"${dc[@]}" run --rm --no-deps backend alembic upgrade head
"${dc[@]}" run --rm --no-deps backend alembic current --check-heads
phase=startup
"${dc[@]}" up -d --wait --wait-timeout 90 nginx
port=$("${dc[@]}" port nginx 80)
[[ $port =~ ^127\.0\.0\.1:[0-9]+$ ]]
check() {
  phase=$1
  python3 verify-stack.py "${port##*:}" "$phase"
  echo "- PASS: $phase" >> "$GITHUB_STEP_SUMMARY"
}
check baseline
check business
for dependency in redis postgres; do
  phase="stop $dependency"
  "${dc[@]}" stop -t 5 "$dependency"
  check "$dependency-down"
  phase="restart $dependency"
  "${dc[@]}" up -d --wait --wait-timeout 60 "$dependency"
  check "$dependency-restored"
done
check persisted
