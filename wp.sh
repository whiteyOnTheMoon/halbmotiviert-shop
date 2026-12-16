#!/usr/bin/env bash
# WP-CLI im Container ausführen, z. B.: ./wp.sh plugin list
set -euo pipefail
cd "$(dirname "$0")"
exec docker compose run --rm wpcli wp "$@"
