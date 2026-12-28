# Build stage: the same packages the CI job installs, then a release build.
FROM crystallang/crystal:1.22.3 AS build
RUN apt-get update \
 && apt-get install -y --no-install-recommends libreadline-dev libevent-dev libssl-dev libxml2-dev libyaml-dev libgmp-dev lld \
 && rm -rf /var/lib/apt/lists/*
# Link with lld: the image's binutils 2.46 `ld` overflows the symbol version index once the app exports more
# than 32767 Crystal symbols, and the binary then fails at start with `undefined symbol: environ`.
ENV CC="cc -fuse-ld=lld"
WORKDIR /app
COPY shard.yml shard.lock* ./
RUN shards install
COPY . .
# `--build-arg MODE=` builds in some minutes what takes a quarter of an hour with --release. compose.yml uses it to try things out.
ARG MODE="--release --no-debug"
RUN mkdir -p bin && crystal build $MODE src/server.cr -o bin/hub \
 && for program in worker migrate maintainer; do crystal build $MODE src/$program.cr -o bin/$program; done

# Runtime stage: only the shared libraries the binary links against.
FROM ubuntu:26.04
RUN apt-get update \
 && apt-get install -y --no-install-recommends ca-certificates curl tzdata libssl3t64 libyaml-0-2 libevent-2.1-7t64 libpcre2-8-0 libgc1 libxml2-16 libgmp10 zlib1g \
 && rm -rf /var/lib/apt/lists/* \
 && useradd --system --uid 10001 --home-dir /app app
WORKDIR /app
COPY --from=build /app/bin/ ./
COPY --from=build /app/public ./public
COPY --from=build /app/config ./config
COPY start.sh ./
# Files of training runs. Mount a volume here, or they are gone with the container.
RUN mkdir -p storage/blobs && chown -R app storage
VOLUME /app/storage
USER app

# CSRF_SECRET, SESSION_SECRET, CHAT_SECRET, SAFETY_MODEL, SAFETY_URL and DATABASE_URL are required in production:
# pass them with `docker run -e`; they are deliberately not part of the image (.dockerignore keeps .env* out,
# and real environment variables win over any .env file anyway).
# TZ: Crystal cannot read the zone from /etc/localtime on this base image; override with `-e TZ=...`.
ENV CRYSTAL_ENV=production HOST=0.0.0.0 PORT=4000 TZ=UTC
EXPOSE 4000
HEALTHCHECK --interval=10s --timeout=3s --start-period=5s --retries=3 \
  CMD curl -fsS "http://127.0.0.1:${PORT}/health" || exit 1
CMD ["./hub"]
