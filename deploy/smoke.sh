#!/usr/bin/env bash
set -euo pipefail
case "$1" in
  backend)
    bash -n deploy/receive.sh
    shellcheck deploy/*.sh
    docker run --rm "$2" python -c 'import app.main'
    ;;
  frontend)
    test "$(docker run --rm "$2" cat /usr/share/nginx/html/revision.txt)" = "$GITHUB_SHA"
    ;;
  *) exit 1 ;;
esac
