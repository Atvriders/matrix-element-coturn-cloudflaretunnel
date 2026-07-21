FROM alpine:3.24

RUN apk add --no-cache bash gettext docker-cli

WORKDIR /setup

COPY .env.example .env.example
COPY docker-compose.yml docker-compose.yml
COPY setup.sh setup.sh
COPY entrypoint.sh entrypoint.sh
COPY coturn.conf.template coturn.conf.template
COPY livekit.yaml.template livekit.yaml.template
COPY element-config.json.template element-config.json.template
COPY element-call-config.json.template element-call-config.json.template
COPY synapse-overrides.yaml.template synapse-overrides.yaml.template

RUN chmod +x setup.sh entrypoint.sh

# Mount your project directory to /output and provide a .env file.
# Example:
#   docker run --rm \
#     --network host \
#     -v $(pwd):/output \
#     -v /var/run/docker.sock:/var/run/docker.sock \
#     -e HOST_PWD="$(pwd)" \
#     ghcr.io/atvriders/matrix-element-coturn-cloudflaretunnel
#
# This generates all config files into /output and creates synapse_data/.
# --network host is required on NATed hosts (TURN_EXTERNAL_IP set) so
# setup.sh's coturn allowed-peer-ip detection sees the host's real LAN
# route instead of the container's bridge network.

VOLUME ["/output"]

ENTRYPOINT ["bash", "/setup/entrypoint.sh"]
