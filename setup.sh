#!/usr/bin/env bash
# setup.sh — run once before "docker compose up -d"
# Generates all config files from templates using values in .env
set -euo pipefail

# ── Check .env exists ─────────────────────────────────────────────
if [ ! -f .env ]; then
  echo "ERROR: .env not found."
  echo "  cp .env.example .env  then fill in all values."
  exit 1
fi

# Load .env into the environment
set -a
# shellcheck disable=SC1091
source .env
set +a

# ── Generate config files from templates ─────────────────────────
echo "Generating coturn.conf..."
envsubst < coturn.conf.template > coturn.conf

echo "Generating livekit.yaml..."
envsubst < livekit.yaml.template > livekit.yaml

echo "Generating element-config.json..."
envsubst < element-config.json.template > element-config.json

echo "Generating synapse-overrides.yaml..."
envsubst < synapse-overrides.yaml.template > synapse-overrides.yaml

# ── Generate Synapse base config (signing keys, listeners, etc.) ──
if [ -f synapse_data/homeserver.yaml ]; then
  echo "synapse_data/homeserver.yaml already exists — skipping generation."
else
  echo "Generating Synapse base config..."
  mkdir -p synapse_data
  docker run --rm \
    -v "$(pwd)/synapse_data:/data" \
    -e SYNAPSE_SERVER_NAME="${MATRIX_DOMAIN}" \
    -e SYNAPSE_REPORT_STATS=no \
    matrixdotorg/synapse:latest generate
  echo "Synapse base config written to synapse_data/homeserver.yaml"
fi

echo ""
echo "All config files generated. Start the stack with:"
echo "  docker compose up -d"
