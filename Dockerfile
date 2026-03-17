FROM alpine:3.19

RUN apk add --no-cache bash gettext docker-cli

WORKDIR /setup

COPY .env.example .env.example
COPY docker-compose.yml docker-compose.yml
COPY setup.sh setup.sh
COPY coturn.conf.template coturn.conf.template
COPY livekit.yaml.template livekit.yaml.template
COPY element-config.json.template element-config.json.template
COPY synapse-overrides.yaml.template synapse-overrides.yaml.template

RUN chmod +x setup.sh

# Mount your project directory to /output and provide a .env file.
# Example:
#   docker run --rm \
#     -v $(pwd):/output \
#     -v $(pwd)/.env:/setup/.env:ro \
#     -v /var/run/docker.sock:/var/run/docker.sock \
#     ghcr.io/atvriders/matrix-element-coturn-cloudflaretunnel
#
# This generates all config files into /output and creates synapse_data/.

VOLUME ["/output"]

ENTRYPOINT ["bash", "-c", "cp -n .env.example /output/.env.example && cp docker-compose.yml /output/docker-compose.yml && cp *.template /output/ && cd /output && bash /setup/setup.sh"]
