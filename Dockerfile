ARG NODE_MAJOR=22
FROM node:${NODE_MAJOR}-bookworm AS build
RUN apt-get update && apt-get install -y --no-install-recommends build-essential cmake git python3 curl ca-certificates liblua5.4-dev libsqlite3-dev libevent-dev liblzma-dev zlib1g-dev lua5.4
WORKDIR /src
COPY deploy.sh upstream.lock port_2pick.py CMakeLists.txt ./
COPY native/ native/
COPY scripts/ scripts/
COPY config/config.json.example config/generate-config.py config/
COPY 2pick/ 2pick/
COPY replay/expansions/script/special.lua replay/expansions/script/special.lua
RUN KEEP_CRLF=1 DEPS_MODE=system BUILD_ONLY=1 WORK_4082=/build408 bash deploy.sh \
    && mkdir /app \
    && cp -a /build408/dependencies.txt /build408/*.js /build408/package*.json /build408/data /build408/data-manager /build408/msg-polyfill /build408/node_modules /build408/ygopro /app/ \
    && find /app/ygopro -name .git -type f -delete \
    && luac5.4 -p /app/ygopro/expansions/script/special.lua \
    && chmod -R a+rX /app

FROM node:${NODE_MAJOR}-bookworm-slim
RUN apt-get update && apt-get install -y --no-install-recommends python3 ca-certificates liblua5.4-0 libsqlite3-0 libevent-2.1-7 libevent-pthreads-2.1-7 liblzma5 zlib1g \
    && rm -rf /var/lib/apt/lists/* \
    && mkdir -p /app/config /app/replays /app/decks /app/logs \
    && chown node:node /app /app/config /app/replays /app/decks /app/logs
WORKDIR /app
COPY --from=build /app/ /app/
COPY config/config.json.example config/generate-config.py /opt/408/config/
COPY scripts/container-start.sh scripts/wait-tcp.py scripts/runtime.py scripts/allocate-ports.py scripts/keep-secrets.py /opt/408/scripts/
USER node
ENV PORT_4082=4082
EXPOSE 4082/tcp
HEALTHCHECK --interval=15s --start-period=30s --timeout=5s CMD ["python3", "/opt/408/scripts/runtime.py", "health", "/app"]
ENTRYPOINT ["bash", "/opt/408/scripts/container-start.sh"]
