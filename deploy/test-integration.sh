#!/usr/bin/env bash
set -euo pipefail
# A disposable checkout only. Never overwrite a developer's env file.
[[ ${GITHUB_ACTIONS:-} == true && ! -e ../.env ]] || exit 1
printf 'POSTGRES_PASSWORD=postgres\n' > ../.env
dc=(docker compose -p "ci-${GITHUB_RUN_ID}-${GITHUB_RUN_ATTEMPT}" -f ../deploy/docker-compose.yml -f ../deploy/docker-compose.test.yml)
trap '"${dc[@]}" down -v' EXIT
"${dc[@]}" up -d --wait --wait-timeout 120 postgres redis
export DATABASE_URL=postgresql+asyncpg://postgres:postgres@localhost:55432/knowledge_agent
alembic upgrade head
TEST_DATABASE_URL="$DATABASE_URL" TEST_REDIS_URL=redis://localhost:56379/0 pytest -m integration
