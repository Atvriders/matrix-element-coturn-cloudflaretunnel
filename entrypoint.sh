#!/usr/bin/env bash
set -euo pipefail
cd /setup
if [ ! -e /output/.env.example ]; then cp .env.example /output/.env.example; fi
for f in docker-compose.yml *.template; do
  if [ -e "/output/$f" ]; then
    if ! cmp -s "$f" "/output/$f"; then
      echo "NOTE: keeping existing /output/$f (image version saved as $f.dist)"
      cp "$f" "/output/$f.dist"
    fi
  else
    cp "$f" "/output/$f"
  fi
done
cd /output
exec bash /setup/setup.sh
