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

# ── Guard against Windows (CRLF) line endings ─────────────────────
if grep -q $'\r' .env; then
  echo "ERROR: .env has Windows (CRLF) line endings — fix with: sed -i 's/\r$//' .env"
  exit 1
fi

# Load .env into the environment
set -a
# shellcheck disable=SC1091
source .env
set +a

# ── Validate required variables ───────────────────────────────────
required_vars="MATRIX_DOMAIN SYNAPSE_HOST TURN_HOST POSTGRES_PASSWORD SYNAPSE_MACAROON_SECRET SYNAPSE_REGISTRATION_SHARED_SECRET TURN_SHARED_SECRET TURN_MIN_PORT TURN_MAX_PORT TURN_PORT ELEMENT_CALL_HOST LIVEKIT_HOST LIVEKIT_JWT_HOST LIVEKIT_KEY LIVEKIT_SECRET"
validation_failed=0
for v in $required_vars; do
  val="${!v:-}"
  if [ -z "$val" ]; then
    echo "ERROR: $v is not set in .env"
    validation_failed=1
  elif [[ "$val" == change_me* || "$val" == *example.com* ]]; then
    echo "ERROR: $v still has a placeholder value ($val) — edit .env"
    validation_failed=1
  fi
done
if [ "$validation_failed" -eq 1 ]; then
  exit 1
fi

# ── Self-heal: docker may have created these as directories ──────
# (e.g. if "docker compose up" was run before setup.sh, bind-mounting
# a file that doesn't exist yet creates a directory in its place)
for f in coturn.conf livekit.yaml element-config.json element-call-config.json synapse-overrides.yaml; do
  if [ -d "$f" ]; then
    echo "NOTE: $f exists as a directory (likely created by docker compose before setup.sh ran) — removing it"
    rm -rf "$f"
  fi
done

# ── Generate config files from templates ─────────────────────────
echo "Generating coturn.conf..."
envsubst < coturn.conf.template > coturn.conf

if [ -n "${TURN_EXTERNAL_IP:-}" ]; then
  echo "external-ip=${TURN_EXTERNAL_IP}" >> coturn.conf
  # NATed host: relay-to-relay calls must not be killed by the denied-peer-ip
  # block, so whitelist the local relay address.
  local_ip="$(ip route get 1.1.1.1 2>/dev/null | awk '{for(i=1;i<=NF;i++) if($i=="src"){print $(i+1); exit}}' || true)"
  if [ -n "$local_ip" ]; then
    echo "allowed-peer-ip=${local_ip}" >> coturn.conf
  fi
fi

echo "Generating livekit.yaml..."
envsubst < livekit.yaml.template > livekit.yaml

echo "Generating element-config.json..."
envsubst < element-config.json.template > element-config.json

echo "Generating element-call-config.json..."
envsubst < element-call-config.json.template > element-call-config.json

echo "Generating synapse-overrides.yaml..."
envsubst < synapse-overrides.yaml.template > synapse-overrides.yaml

# ── Generate Synapse base config (signing keys, listeners, etc.) ──
if [ -f synapse_data/homeserver.yaml ]; then
  echo "synapse_data/homeserver.yaml already exists — skipping generation."
else
  # docker-in-docker note: when this script runs inside the GHCR setup
  # image, "docker run" below is executed by the HOST docker daemon (via
  # the mounted socket), so a container-relative "$(pwd)" bind-mount would
  # resolve against the HOST filesystem and land the signing key in a
  # phantom path. HOST_PWD must carry the real host path in that case.
  if [ -f /.dockerenv ] && [ -z "${HOST_PWD:-}" ]; then
    echo "ERROR: running inside the setup container requires -e HOST_PWD=\"\$(pwd)\" (absolute host path of your project directory)"
    exit 1
  fi
  case "${HOST_PWD:-/}" in /*) ;; *) echo "ERROR: HOST_PWD must be an absolute path"; exit 1 ;; esac

  echo "Generating Synapse base config..."
  mkdir -p synapse_data
  docker run --rm \
    -v "${HOST_PWD:-$PWD}/synapse_data:/data" \
    -e SYNAPSE_SERVER_NAME="${MATRIX_DOMAIN}" \
    -e SYNAPSE_REPORT_STATS=no \
    ghcr.io/element-hq/synapse:latest generate
  echo "Synapse base config written to synapse_data/homeserver.yaml"
fi

echo ""
echo "All config files generated. Start the stack with:"
echo "  docker compose up -d"
