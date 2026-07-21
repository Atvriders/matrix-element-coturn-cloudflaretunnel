# Matrix · Element · Coturn · LiveKit

Fully self-hosted Matrix homeserver stack with 1:1 calls, group calls, and screen sharing — Synapse, Element Web, Element Call, LiveKit, and coturn, fronted entirely by **Cloudflare Tunnel** for HTTPS (no nginx, no Certbot). Only the small slice of traffic that Cloudflare Tunnels genuinely cannot carry — TURN and SFU media (UDP/TCP) — talks to your server's public IP directly.

## What you get

| Feature | How it works |
|---|---|
| Federation | Synapse serves `/.well-known/matrix/server`, discoverable by other homeservers |
| Account creation / login | Element Web at `chat.example.com`, or any Matrix client pointed at `matrix.example.com` |
| 1:1 voice/video calls | Legacy WebRTC; NAT traversal via coturn (direct, bypasses Cloudflare) |
| 1:1 screen sharing | WebRTC, same path as 1:1 calls |
| Group calls | MatrixRTC via the LiveKit SFU, brokered by lk-jwt-service |
| Group screen sharing | MatrixRTC via the LiveKit SFU |
| Standalone/guest call links | The `element-call` container, a separate SPA at `call.example.com` |

Element Web has bundled Element Call internally since roughly v1.11.97 — for logged-in users, group calls started *inside* Element Web use that **bundled** copy, not the standalone `element-call` container. The standalone container exists for guest links (`guest_spa_url`) and for people who want to hit Element Call directly without going through Element Web.

## Architecture

```
                                Internet
                                   │
                        ┌──────────┴──────────┐
                        │   Cloudflare edge    │
                        │  (TLS termination)   │
                        └──────────┬───────────┘
                                   │  cloudflared tunnel
                                   │  (outbound-only, HTTP/WebSocket)
                                   ▼
                     host, 127.0.0.1-bound tunnel targets
                     ┌─────────────────────────────────┐
                     │  :8008  synapse                  │
                     │  :8080  element (Element Web)     │
                     │  :8090  element-call (SPA)        │
                     │  :8089  livekit-jwt (lk-jwt-svc)  │
                     │  :7880  livekit (signaling only)  │
                     └─────────────────────────────────┘

  Browser ── direct connections, bypass Cloudflare entirely ──────────────┐
     │                                                                     │
     ├─ 1:1 calls ─────► coturn (host networking)                         │
     │                    3478/tcp+udp (STUN/TURN)                        │
     │                    49152–49999/udp (relay)                         │
     │                                                                     │
     └─ group call media ─► LiveKit SFU                                   │
                              7881/tcp (ICE-over-TCP fallback)             │
                              50000–50200/udp (WebRTC media)               │
                                                                            │
                                              server's public IP  ◄────────┘
```

Each box above is one container; here's what's actually pulled and run:

| Service | Image |
|---|---|
| Synapse | `ghcr.io/element-hq/synapse:latest` |
| PostgreSQL (`synapse_db`) | `postgres:16-alpine` |
| Element Web | `vectorim/element-web:latest` |
| Element Call | `ghcr.io/element-hq/element-call:latest` |
| LiveKit | `livekit/livekit-server:latest` |
| lk-jwt-service (`livekit-jwt` in `docker-compose.yml`) | `ghcr.io/element-hq/lk-jwt-service:latest` |
| coturn | `coturn/coturn:latest` |

## Domains

All hostnames below are configured via `.env` and substituted into the generated configs and the Cloudflare Tunnel ingress rules.

| Hostname (`.env` var) | Purpose | Reached via | Cloudflare DNS |
|---|---|---|---|
| `example.com` (`MATRIX_DOMAIN`) | Matrix `server_name` — user IDs are `@user:example.com`; serves `/.well-known/matrix/server` + `/client` (federation delegation, client discovery, MatrixRTC `rtc_foci`) | CF Tunnel → `http://localhost:8008` (apex ingress rule) | Proxied tunnel CNAME |
| `matrix.example.com` (`SYNAPSE_HOST`) | Synapse client-server + federation API | CF Tunnel → `http://localhost:8008` | Proxied tunnel CNAME |
| `chat.example.com` (`ELEMENT_HOST`) | Element Web SPA | CF Tunnel → `http://localhost:8080` | Proxied tunnel CNAME |
| `call.example.com` (`ELEMENT_CALL_HOST`) | Standalone Element Call SPA (guest links) | CF Tunnel → `http://localhost:8090` | Proxied tunnel CNAME |
| `livekit.example.com` (`LIVEKIT_HOST`) | LiveKit signaling (wss) | CF Tunnel → `http://localhost:7880` | Proxied tunnel CNAME |
| `livekit-jwt.example.com` (`LIVEKIT_JWT_HOST`) | MatrixRTC auth service — browser exchanges a Matrix OpenID token for a LiveKit JWT | CF Tunnel → `http://localhost:8089` | Proxied tunnel CNAME |
| `turn.example.com` (`TURN_HOST`) | coturn STUN/TURN for 1:1 calls | **Direct** to the server's public IP — never through Cloudflare | **DNS-only (grey-cloud) A record — MUST NOT be proxied or tunneled** |

> **Warning — `turn.example.com` must be DNS-only.** Proxying or tunneling it will break every 1:1 call: coturn needs raw UDP, and Cloudflare Tunnel cannot carry it. In the Cloudflare dashboard, this record's cloud icon must be **grey**, not orange.

## Ports & protocols

| Port(s) | Protocol | Service | Exposure | Purpose |
|---|---|---|---|---|
| 8008 | TCP / HTTP | Synapse | 127.0.0.1 only (tunnel target) | Matrix client-server + federation API (+ well-known) |
| 8080 | TCP / HTTP | Element Web | 127.0.0.1 only (tunnel target) | Static SPA (container port 80) |
| 8090 | TCP / HTTP | Element Call | 127.0.0.1 only (tunnel target) | Static SPA (container port 8080) |
| 8089 | TCP / HTTP | lk-jwt-service | 127.0.0.1 only (tunnel target) | REST `/sfu/get`, `/healthz` (container port 8080) |
| 7880 | TCP / HTTP + WebSocket | LiveKit | 127.0.0.1 only (host networking + loopback bind; tunnel target) | SFU signaling |
| 7881 | TCP / ICE-over-TCP (DTLS-SRTP) | LiveKit | **Open in firewall** (direct) | Media fallback for UDP-blocked clients |
| 50000–50200 | UDP / ICE + DTLS-SRTP | LiveKit | **Open in firewall** (direct) | WebRTC media |
| 3478 | TCP+UDP / STUN + TURN | coturn (host net) | **Open in firewall** (direct) | 1:1 call NAT traversal |
| 49152–49999 | UDP / TURN relay (SRTP) | coturn (host net) | **Open in firewall** (direct) | Relayed 1:1 media (deliberately disjoint from LiveKit's range) |
| 5432 | TCP / PostgreSQL | synapse_db | Internal Docker network only | Synapse database |

Ports that must be **free on the host** before you start: `8008`, `8080` (likeliest collision), `8089`, `8090`, `7880`, `7881`, `3478`, `49152`–`50200/udp`.

## Step-by-step setup

### 1. Prerequisites

- A Linux server with a public IP address
- Docker + the Docker Compose plugin
- A domain managed on Cloudflare
- `cloudflared` installed on the server

### 2. Cloudflare Tunnel

```bash
cloudflared tunnel login
cloudflared tunnel create matrix-stack
```

Write `/etc/cloudflared/config.yml` (or `~/.cloudflared/config.yml`):

```yaml
tunnel: <UUID>
credentials-file: /root/.cloudflared/<UUID>.json

ingress:
  # Block Synapse's admin API from the public internet — must sit ABOVE
  # the main matrix.example.com rule below. The apex (example.com) also
  # routes to Synapse further down, so it gets the same block rule,
  # placed above its own catch-all rule.
  - hostname: matrix.example.com
    path: ^/_synapse/admin
    service: http_status:404

  - hostname: matrix.example.com
    service: http://localhost:8008

  - hostname: chat.example.com
    service: http://localhost:8080

  - hostname: call.example.com
    service: http://localhost:8090

  - hostname: livekit.example.com
    service: http://localhost:7880

  - hostname: livekit-jwt.example.com
    service: http://localhost:8089

  # Block Synapse's admin API on the apex too — same reasoning as above.
  - hostname: example.com
    path: ^/_synapse/admin
    service: http_status:404

  # Apex — see "Apex /.well-known" below for the two possible scenarios.
  - hostname: example.com
    service: http://localhost:8008

  - service: http_status:404
```

Install it as a service (or run it in the foreground first to confirm it works):

```bash
sudo cloudflared service install
# or, to test interactively first:
cloudflared tunnel run matrix-stack
```

### 3. DNS

Six of the seven hostnames route through the tunnel you just created — point them at it now that `matrix-stack` exists:

```bash
cloudflared tunnel route dns matrix-stack example.com
cloudflared tunnel route dns matrix-stack matrix.example.com
cloudflared tunnel route dns matrix-stack chat.example.com
cloudflared tunnel route dns matrix-stack call.example.com
cloudflared tunnel route dns matrix-stack livekit.example.com
cloudflared tunnel route dns matrix-stack livekit-jwt.example.com
```

The seventh — `turn.example.com` — bypasses the tunnel entirely. Add it **manually** in the Cloudflare DNS dashboard as a plain **A record pointing at your server's public IP**, with the proxy status set to **DNS only (grey cloud)**. Do not route it through the tunnel.

### 4. Apex `/.well-known` — two scenarios

The apex domain (`example.com`) must serve `/.well-known/matrix/server` and `/.well-known/matrix/client`. Which approach you use depends on whether the apex is otherwise unused.

**Scenario A — the apex is free (recommended)**

Point the apex ingress rule straight at Synapse, with the same admin-API block rule used for `matrix.example.com` above it:

```yaml
  - hostname: example.com
    path: ^/_synapse/admin
    service: http_status:404

  - hostname: example.com
    service: http://localhost:8008
```

Synapse already serves both well-known files itself — `serve_server_wellknown` and `extra_well_known_client_content` are pre-configured by this stack (including the MatrixRTC `rtc_foci` entry), so nothing else is needed.

**Scenario B — the apex already hosts a website**

- **(i) That site runs on this same tunnel/host:** add a path-scoped rule **above** the site's own rule, so only the well-known paths are redirected to Synapse and everything else still reaches the existing site:

  ```yaml
    - hostname: example.com
      path: ^/\.well-known/matrix/.*
      service: http://localhost:8008

    - hostname: example.com
      service: http://localhost:<your-existing-site-port>
  ```

- **(ii) The site is hosted elsewhere entirely:** serve two static JSON files from it yourself:

  `/.well-known/matrix/server`:
  ```json
  {"m.server": "matrix.example.com:443"}
  ```

  `/.well-known/matrix/client`:
  ```json
  {
    "m.homeserver": {"base_url": "https://matrix.example.com"},
    "org.matrix.msc4143.rtc_foci": [
      {"type": "livekit", "livekit_service_url": "https://livekit-jwt.example.com"}
    ]
  }
  ```

  Both must be served with `Content-Type: application/json` and `Access-Control-Allow-Origin: *`. A Cloudflare redirect rule, Worker, or response-header snippet can do this instead of touching the origin site.

> **Warning:** without a correctly served apex well-known, federation, external-client login, group calls, **and** lk-jwt-service token validation all break — lk-jwt-service discovers Synapse's federation OpenID API through the same apex well-known document.

### 5. Firewall

Cloudflare Tunnel makes outbound-only connections, so nothing behind it needs an inbound rule. Only open the ports that carry direct (non-tunneled) traffic:

```bash
sudo ufw allow 3478/tcp
sudo ufw allow 3478/udp
sudo ufw allow 49152:49999/udp
sudo ufw allow 7881/tcp
sudo ufw allow 50000:50200/udp
```

Do **not** open `8008`, `8080`, `8089`, `8090`, or `7880` — those are loopback-only tunnel targets, never meant to be reachable from outside the host.

### 6. Clone and configure

```bash
git clone <this repo>
cd matrix-element-coturn
cp .env.example .env
```

Edit `.env` and fill in every value. Generate the secrets:

```bash
# POSTGRES_PASSWORD, TURN_SHARED_SECRET, SYNAPSE_REGISTRATION_SHARED_SECRET
openssl rand -hex 32

# SYNAPSE_MACAROON_SECRET
python3 -c "import secrets; print(secrets.token_hex(32))"

# LIVEKIT_KEY
openssl rand -hex 16

# LIVEKIT_SECRET
openssl rand -hex 32
```

If your server is behind NAT (most cloud VMs are), also set `TURN_EXTERNAL_IP` to the server's public IP — without it, coturn advertises its private address and 1:1 call relaying will fail.

### 7. Run setup.sh

```bash
./setup.sh
```

Run this **before** the first `docker compose up`. It:

- Validates `.env` — fails loudly if a required variable is empty, still holds a `change_me*` or `example.com` placeholder, or the file has CRLF line endings.
- Generates `coturn.conf`, `livekit.yaml`, `element-config.json`, `element-call-config.json`, and `synapse-overrides.yaml` from their templates.
- Appends `external-ip=` and `allowed-peer-ip=` to `coturn.conf` when `TURN_EXTERNAL_IP` is set.
- Generates the Synapse base config (`synapse_data/homeserver.yaml`, including the signing key) via a one-shot `docker run` of the Synapse image — skipped if that file already exists.
- Self-heals a common ordering mistake: if `docker compose up` was ever run *before* `setup.sh`, Docker will have created the not-yet-existing config files as empty **directories** (from the bind mounts). `setup.sh` detects and removes these before generating the real files.

If validation fails, fix the reported variable in `.env` and re-run — the script exits without touching any files.

### 8. Start the stack

```bash
docker compose up -d
```

Confirm everything is healthy:

```bash
docker compose ps
```

You should see every container `Up`, and `synapse_db` reporting `healthy`.

### 9. Create the first (admin) user

```bash
docker exec -it synapse register_new_matrix_user http://localhost:8008 -c /data/overrides.yaml -u admin -a
```

Use `-c /data/overrides.yaml`, **not** `/data/homeserver.yaml`. The registration shared secret that's actually in effect lives in `overrides.yaml` (generated from your `.env` value). `homeserver.yaml` carries a separate, dead, auto-generated secret from the one-shot config generation step — pointing the registration tool at it produces an "HMAC incorrect" error.

### 10. Verify your deployment

Work through these in order — each depends on the previous layer working:

```bash
# Synapse is up and reachable through the tunnel
curl https://matrix.example.com/_matrix/client/versions

# Apex well-known is being served correctly
curl https://example.com/.well-known/matrix/server
curl https://example.com/.well-known/matrix/client   # confirm org.matrix.msc4143.rtc_foci is present
```

- Check federation end-to-end at https://federationtester.matrix.org — all green.
- Log into Element Web at `https://chat.example.com`, create a second account, and exchange messages between the two.
- Place a **1:1 call** with one party off your LAN (e.g. on mobile data) — this exercises coturn.
- Start a **group call** in a room (3+ participants, or via the group-call button) with one party off-LAN — this exercises Element Call → lk-jwt-service → LiveKit.

1:1 calls and group calls use **entirely separate backends** (coturn vs. LiveKit/lk-jwt-service). Passing one test says nothing about the other — test both.

## Containerized setup (GHCR image)

Instead of installing `setup.sh`'s dependencies locally, you can run the setup step in a container:

```bash
docker run --rm \
  --network host \
  -v "$(pwd):/output" \
  -v /var/run/docker.sock:/var/run/docker.sock \
  -e HOST_PWD="$(pwd)" \
  ghcr.io/atvriders/matrix-element-coturn-cloudflaretunnel
```

`HOST_PWD` is **required**: the container talks to the host's Docker daemon over the mounted socket to generate `synapse_data/homeserver.yaml`, and that step needs the real host-side absolute path to bind-mount correctly — a container-relative `$(pwd)` would resolve against the wrong filesystem.

`--network host` is also required if your server is behind NAT (i.e. you're setting `TURN_EXTERNAL_IP`): `setup.sh` auto-detects the host's LAN IP for coturn's `allowed-peer-ip` by asking the kernel for the route to a public address, and without host networking that lookup only sees the container's isolated bridge network, not the host's real LAN route.

Re-running this against an existing checkout preserves any config files you've hand-edited, and stages newer template/image versions alongside them with a `.dist` suffix (e.g. `coturn.conf.dist`) instead of overwriting your copies.

## Troubleshooting

- **Any service misbehaving:** `docker compose logs -f <service>` (e.g. `docker compose logs -f synapse`).
- **`livekit-jwt` (the container that runs `lk-jwt-service`) crash-looping:** check `MATRIX_DOMAIN` in `.env`, then cross-check it against the `LIVEKIT_FULL_ACCESS_HOMESERVERS` entry on the `livekit-jwt` service's `environment:` block in `docker-compose.yml`. That value is hardcoded to `${MATRIX_DOMAIN}` rather than being its own `.env` variable (see the Configuration reference table below), so a wrong `MATRIX_DOMAIN` is the usual root cause. Also check the rest of the LiveKit-related `.env` values — a mismatch between the JWT service's key/secret and `livekit.yaml`'s is the other common cause.
- **Group calls fail on networks that only allow port 443 outbound:** this is a known limitation, not a bug. LiveKit media needs direct access to `7881/tcp` or `50000–50200/udp` — there is no TURN relay for LiveKit in this stack, unlike 1:1 calls.
- **1:1 call relaying fails on a NATed host** (most cloud VMs): set `TURN_EXTERNAL_IP` in `.env` and re-run `./setup.sh`, then `docker compose up -d --force-recreate` for `coturn`.
- **Occasional Cloudflare WebSocket reconnects:** normal. These come from idle-connection closes and periodic releases on Cloudflare's platform; clients (Element Web, LiveKit's client SDK) auto-resume the session.
- **Config files exist as empty directories:** you ran `docker compose up` before `./setup.sh`. Just run `./setup.sh` — it detects and self-heals this.

## Upgrades & backups

**Back up:**

- `.env`
- `synapse_data/`, especially `*.signing.key` — irreplaceable; losing it breaks federation permanently (other servers will reject your homeserver's future events).
- A database dump:
  ```bash
  docker exec synapse_db pg_dump -U synapse synapse > backup.sql
  ```

`media_store` (inside `synapse_data/`) grows unboundedly with uploaded files. If you need to cap it, Synapse's `media_retention.remote_media_lifetime` setting is safe to enable (it only prunes cached copies of *other* servers' media, which get re-fetched on demand). `local_media_lifetime` is not safe to enable casually — it deletes your own users' uploads outright.

**Upgrading:**

```bash
docker compose pull
docker compose up -d
```

`element-call`, `livekit-jwt`, and `livekit` must be bumped **together**. MatrixRTC's protocol between these three is still pre-1.0 and version-coupled — updating one without the others can silently break group calls.

**Upgrading an existing deployment:**

If your deployment predates this revision of the stack (i.e. `git pull` brought in changes to `docker-compose.yml`/the templates, rather than a fresh clone), do the following once, in order, before your next `docker compose up -d`:

1. Run `./setup.sh` again. It generates `element-call-config.json`, which didn't exist in earlier versions of this stack — `docker compose up` now bind-mounts it and **fails loudly** if it's missing. That failure is expected on the first upgrade; running `setup.sh` is the fix.
2. `sudo chown -R 991:991 synapse_data`. Earlier versions of this stack ran Synapse as root, so `synapse_data/` (especially `media_store/`) is root-owned on disk. Synapse now runs as uid `991` and will otherwise fail media uploads/thumbnails with permission errors.
3. Check `TURN_MAX_PORT` in your existing `.env` — if it's still the old default `65535`, change it to `49999` (the old range overlapped LiveKit's `50000-50200/udp`). Then re-run `./setup.sh` and start with `docker compose up -d --force-recreate`.

## Configuration reference

### `.env` variables

| Variable | Required? | Purpose |
|---|---|---|
| `MATRIX_DOMAIN` | Required | Matrix `server_name` / apex domain |
| `SYNAPSE_HOST` | Required | Synapse subdomain |
| `ELEMENT_HOST` | Documentation-only | Element Web subdomain |
| `TURN_HOST` | Required | coturn subdomain (DNS-only) |
| `POSTGRES_PASSWORD` | Required, sensitive | `synapse_db` password |
| `SYNAPSE_MACAROON_SECRET` | Required, sensitive | Matrix token signing secret |
| `SYNAPSE_REGISTRATION_SHARED_SECRET` | Required, sensitive | Creates the first admin user; used by `register_new_matrix_user` |
| `TURN_SHARED_SECRET` | Required, sensitive | Shared secret between Synapse and coturn for TURN credentials |
| `TURN_MIN_PORT` | Required (default `49152`) | Start of coturn's relay port range |
| `TURN_MAX_PORT` | Required (default `49999`) | End of coturn's relay port range |
| `TURN_PORT` | Required (default `3478`) | coturn STUN/TURN listen port |
| `TURN_EXTERNAL_IP` | Optional — **required on NATed hosts** (e.g. cloud VMs) | Appended into `coturn.conf` as `external-ip=` + `allowed-peer-ip=` |
| `ELEMENT_CALL_HOST` | Required | Standalone Element Call SPA subdomain |
| `LIVEKIT_HOST` | Required | LiveKit signaling subdomain |
| `LIVEKIT_JWT_HOST` | Required | lk-jwt-service (MatrixRTC auth) subdomain |
| `LIVEKIT_KEY` | Required, sensitive | LiveKit API key |
| `LIVEKIT_SECRET` | Required, sensitive | LiveKit API secret |

`TURNS_PORT` and `ALLOW_GUEST_ACCESS` are not used by this stack — there is no TLS-TURN listener (no port 5349 anywhere), and guest access is not toggled through `.env`.

### Generated files

All configuration lives in `.env`. The files below are generated by `setup.sh` from templates and are gitignored — never edit them directly, your changes will be overwritten on the next run.

| Generated file | Template | Notes |
|---|---|---|
| `coturn.conf` | `coturn.conf.template` | TURN server config; `setup.sh` appends `external-ip=`/`allowed-peer-ip=` when `TURN_EXTERNAL_IP` is set |
| `livekit.yaml` | `livekit.yaml.template` | LiveKit SFU config |
| `element-config.json` | `element-config.json.template` | Element Web client config |
| `element-call-config.json` | `element-call-config.json.template` | Standalone Element Call SPA config |
| `synapse-overrides.yaml` | `synapse-overrides.yaml.template` | Synapse overrides — DB connection, well-known serving, MatrixRTC `rtc_foci`, TURN URIs, rate-limit tuning |
| `synapse_data/homeserver.yaml` | *(none — one-shot `docker run generate`)* | Synapse's base config, including the signing key; generated once and left alone on subsequent runs |

### Re-running setup

If you change any `.env` value:

```bash
./setup.sh
docker compose up -d --force-recreate
```

`setup.sh` will not touch `synapse_data/homeserver.yaml` once it exists. Deleting `synapse_data/` to force regeneration also deletes your signing key, which breaks federation — do this only if you understand that tradeoff. Also note `synapse_data/` ends up owned by uid `991` (Synapse's in-container user), so editing or deleting files under it from the host generally needs `sudo`.
