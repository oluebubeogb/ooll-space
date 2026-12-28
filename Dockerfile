# syntax=docker/dockerfile:1
# ---------------------------------------------------------------------------
# ooll.space - multi-stage build producing a small, non-root release image.
# ---------------------------------------------------------------------------
ARG ELIXIR_VERSION=1.18.4
ARG OTP_VERSION=27.3.4.16
ARG DEBIAN_VERSION=bookworm-20260824-slim
ARG BUILDER_IMAGE="hexpm/elixir:${ELIXIR_VERSION}-erlang-${OTP_VERSION}-debian-${DEBIAN_VERSION}"
ARG RUNNER_IMAGE="debian:${DEBIAN_VERSION}"

FROM ${BUILDER_IMAGE} AS builder

RUN apt-get update -y \
 && apt-get install -y --no-install-recommends build-essential git ca-certificates curl \
 && rm -rf /var/lib/apt/lists/*

WORKDIR /app
ENV MIX_ENV=prod
RUN mix local.hex --force && mix local.rebar --force

# Dependencies first for layer caching
COPY mix.exs mix.lock ./
RUN mix deps.get --only $MIX_ENV
RUN mkdir config
COPY config/config.exs config/${MIX_ENV}.exs config/
RUN mix deps.compile

# Tailwind/esbuild binaries.
# Downloaded with curl (system CA store) instead of `mix assets.setup`: the
# Erlang TLS client fails against GitHub's chain with
# `bad_cert, max_path_length_reached`, so `tailwind.install` cannot fetch it.
ARG TAILWIND_VERSION=4.3.3
ARG ESBUILD_VERSION=0.25.4
RUN set -eu; \
    arch="$(dpkg --print-architecture)"; \
    case "$arch" in \
      amd64) arch=x64 ;; \
      arm64) arch=arm64 ;; \
      *) echo "unsupported architecture: $arch" >&2; exit 1 ;; \
    esac; \
    mkdir -p _build; \
    curl -fsSL "https://github.com/tailwindlabs/tailwindcss/releases/download/v${TAILWIND_VERSION}/tailwindcss-linux-${arch}" \
      -o "_build/tailwind-linux-${arch}-${TAILWIND_VERSION}"; \
    chmod +x "_build/tailwind-linux-${arch}-${TAILWIND_VERSION}"; \
    curl -fsSL "https://registry.npmjs.org/@esbuild/linux-${arch}/-/linux-${arch}-${ESBUILD_VERSION}.tgz" \
      -o /tmp/esbuild.tgz; \
    tar -xzf /tmp/esbuild.tgz -C /tmp; \
    mv /tmp/package/bin/esbuild "_build/esbuild-linux-${arch}"; \
    chmod +x "_build/esbuild-linux-${arch}"; \
    rm -rf /tmp/package /tmp/esbuild.tgz

COPY priv priv
COPY lib lib
COPY assets assets
RUN mix compile
RUN mix assets.deploy

COPY config/runtime.exs config/
COPY rel rel
RUN chmod +x rel/overlays/bin/*
RUN mix release

# ---------------------------------------------------------------------------
FROM ${RUNNER_IMAGE} AS runner

RUN apt-get update -y \
 && apt-get install -y --no-install-recommends libstdc++6 openssl libncurses6 locales ca-certificates curl tini \
 && rm -rf /var/lib/apt/lists/* \
 && sed -i '/en_US.UTF-8/s/^# //g' /etc/locale.gen && locale-gen

ENV LANG=en_US.UTF-8 LANGUAGE=en_US:en LC_ALL=en_US.UTF-8 \
    MIX_ENV=prod PORT=4000 UPLOADS_DIR=/data/uploads HOME=/app

RUN groupadd --system --gid 10001 ooll \
 && useradd --system --uid 10001 --gid ooll --home /app ooll \
 && mkdir -p /app /data/uploads && chown -R ooll:ooll /app /data

WORKDIR /app
COPY --from=builder --chown=ooll:ooll /app/_build/prod/rel/ooll ./

USER ooll
VOLUME ["/data/uploads"]
EXPOSE 4000

HEALTHCHECK --interval=15s --timeout=5s --start-period=40s --retries=5 \
  CMD curl -fsS "http://localhost:${PORT}/health" || exit 1

ENTRYPOINT ["/usr/bin/tini", "--"]
CMD ["/app/bin/server"]
