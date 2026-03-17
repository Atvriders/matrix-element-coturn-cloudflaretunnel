# Matrix · Element · Coturn · LiveKit

Fully self-hosted Matrix stack with video calling and screen sharing, using **Cloudflare Tunnels** for HTTPS — no nginx, no Certbot.

## Services

| Container | Purpose | Exposed via |
|---|---|---|
| `synapse` | Matrix homeserver | Cloudflare Tunnel |
| `synapse_db` | PostgreSQL for Synapse | internal only |
| `element` | Element Web client | Cloudflare Tunnel |
| `element-call` | Group call / screen share UI | Cloudflare Tunnel |
| `livekit` | WebRTC SFU (group calls) | CF Tunnel (signaling) + direct (media) |
| `livekit-jwt` | Matrix → LiveKit token bridge | Cloudflare Tunnel |
| `coturn` | TURN/STUN for 1:1 calls | direct (UDP, host network) |

## Prerequisites

- A server with Docker and Docker Compose installed
- A Cloudflare account with a domain and `cloudflared` running on the server
- Firewall rules for the ports listed below

## Firewall — ports that must be open directly

Cloudflare Tunnels only proxy HTTP/WebSocket. UDP traffic must bypass it.

| Port(s) | Protocol | Service |
|---|---|---|
| 3478 | UDP + TCP | Coturn STUN/TURN |
| 5349 | UDP + TCP | Coturn TURN over TLS |
| 49152–65535 | UDP | Coturn relay range |
| 7881 | TCP | LiveKit media fallback |
| 50000–50200 | UDP | LiveKit WebRTC media |

## Cloudflare Tunnel config

Add these ingress rules to your tunnel's `config.yml` (or via the dashboard):

```yaml
ingress:
  - hostname: matrix.example.com
    service: http://localhost:8008      # Synapse

  - hostname: chat.example.com
    service: http://localhost:8080      # Element Web

  - hostname: call.example.com
    service: http://localhost:8090      # Element Call

  - hostname: livekit.example.com
    service: http://localhost:7880      # LiveKit signaling (WebSocket)

  - hostname: livekit-jwt.example.com
    service: http://localhost:8089      # JWT bridge

  - service: http_status:404
```

## Setup

### 1. Clone and configure environment

```bash
cp .env.example .env
```

Edit `.env` and fill in all values. Generate secrets with:

```bash
# Postgres password
openssl rand -hex 32

# Synapse macaroon secret
python3 -c "import secrets; print(secrets.token_hex(32))"

# TURN shared secret
openssl rand -hex 32

# LiveKit key (short) and secret (long)
openssl rand -hex 16   # LIVEKIT_KEY
openssl rand -hex 32   # LIVEKIT_SECRET
```

### 2. Configure Coturn

Edit `coturn.conf`:
- Set `realm` and `server-name` to your TURN hostname (e.g. `turn.example.com`)
- Replace `REPLACE_WITH_TURN_SHARED_SECRET` with your `TURN_SHARED_SECRET` from `.env`

### 3. Configure LiveKit

Edit `livekit.yaml`:
- Replace `LIVEKIT_KEY_HERE` with your `LIVEKIT_KEY`
- Replace `LIVEKIT_SECRET_HERE` with your `LIVEKIT_SECRET`

These must match exactly what you set in `.env`.

### 4. Configure Element Web

Edit `element-config.json`:
- Replace `matrix.example.com` with your Synapse hostname
- Replace `example.com` with your Matrix domain
- Replace `call.example.com` in `element_call.url` with your Element Call hostname

### 5. Generate Synapse config

```bash
docker run --rm \
  -v $(pwd)/synapse_data:/data \
  -e SYNAPSE_SERVER_NAME=example.com \
  -e SYNAPSE_REPORT_STATS=no \
  matrixdotorg/synapse:latest generate
```

Then edit `synapse_data/homeserver.yaml` and add:

```yaml
# Database (replace the default SQLite block)
database:
  name: psycopg2
  args:
    user: synapse
    password: YOUR_POSTGRES_PASSWORD
    database: synapse
    host: synapse_db
    cp_min: 5
    cp_max: 10

# Coturn TURN server
turn_uris:
  - "turn:turn.example.com:3478?transport=udp"
  - "turn:turn.example.com:3478?transport=tcp"
turn_shared_secret: YOUR_TURN_SHARED_SECRET
turn_user_lifetime: 86400000
turn_allow_guests: false

# LiveKit / Element Call
experimental_features:
  msc3266_enabled: true

livekit_jwt_service_url: "http://livekit-jwt:8080"
```

### 6. Start everything

```bash
docker compose up -d
```

Check logs:

```bash
docker compose logs -f synapse
docker compose logs -f livekit
```

## What works

| Feature | How |
|---|---|
| 1:1 voice/video calls | WebRTC + Coturn (NAT traversal) |
| 1:1 screen sharing | WebRTC |
| Group calls | LiveKit SFU via Element Call |
| Group screen sharing | LiveKit SFU via Element Call |

## Notes

- **Coturn** and **LiveKit media** use your server's **public IP** directly — not your Cloudflare domain. Clients will connect to the raw IP for all UDP traffic.
- LiveKit signaling (`wss://livekit.example.com`) goes through Cloudflare Tunnel normally.
- The `livekit-jwt` service is only reachable internally — Synapse calls it container-to-container on `http://livekit-jwt:8080`.
