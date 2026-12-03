# Find eligible builder and runner images on Docker Hub. We use Ubuntu/Debian
# instead of Alpine to avoid DNS resolution issues in production.
#
# https://hub.docker.com/r/hexpm/elixir/tags?name=ubuntu
# https://hub.docker.com/_/ubuntu/tags
#
# This file is based on these images:
#
#   - https://hub.docker.com/r/hexpm/elixir/tags - for the build image
#   - https://hub.docker.com/_/debian/tags?name=trixie-20261027-slim - for the release image
#   - https://pkgs.org/ - resource for finding needed packages
#   - Ex: docker.io/hexpm/elixir:1.20.4-erlang-29.1.2-debian-trixie-20261027-slim
#
ARG ELIXIR_VERSION=1.20.4
ARG OTP_VERSION=29.1.2
ARG DEBIAN_VERSION=trixie-20261027-slim

ARG BUILDER_IMAGE="docker.io/hexpm/elixir:${ELIXIR_VERSION}-erlang-${OTP_VERSION}-debian-${DEBIAN_VERSION}"
ARG RUNNER_IMAGE="docker.io/debian:${DEBIAN_VERSION}"

FROM ${BUILDER_IMAGE} AS builder

# install build dependencies
# libvips-dev + pkg-config: the `vix` library (behind `image`) compiles
# against Debian's libvips, which can read HEIC, instead of its own
# bundled copy, which can't (see VIX_COMPILATION_MODE below and the
# README's "Machine setup (Mac)" for the same thing on the Mac).
RUN apt-get update \
  && apt-get install -y --no-install-recommends build-essential git pkg-config libvips-dev \
  && rm -rf /var/lib/apt/lists/*

ENV VIX_COMPILATION_MODE="PLATFORM_PROVIDED_LIBVIPS"

# prepare build dir
WORKDIR /app

# install hex + rebar
RUN mix local.hex --force \
  && mix local.rebar --force

# set build ENV
ENV MIX_ENV="prod"

# install mix dependencies
COPY mix.exs mix.lock ./
RUN mix deps.get --only $MIX_ENV
RUN mkdir config

# copy compile-time config files before we compile dependencies
# to ensure any relevant config change will trigger the dependencies
# to be re-compiled.
COPY config/config.exs config/${MIX_ENV}.exs config/
RUN mix deps.compile

RUN mix assets.setup

COPY priv priv

COPY lib lib

# Compile the release
RUN mix compile

COPY assets assets

# compile assets
RUN mix assets.deploy

# Changes to config/runtime.exs don't require recompiling the code
COPY config/runtime.exs config/

COPY rel rel
RUN mix release

# start a new build stage so that the final image will only contain
# the compiled release and other runtime necessities
FROM ${RUNNER_IMAGE} AS final

# libvips42t64: the image library itself (photo checking and resizing).
# libheif-plugin-libde265: the HEVC decoder that iPhone HEIC photos need;
# without it libvips opens a HEIC file but can't decode its pixels.
# Check on the live machine: ArtsyNeighbor.Release.image_support/0.
RUN apt-get update \
  && apt-get install -y --no-install-recommends libstdc++6 openssl libncurses6 locales ca-certificates \
     libvips42t64 libheif-plugin-libde265 \
  && rm -rf /var/lib/apt/lists/*

# Set the locale
RUN sed -i '/en_US.UTF-8/s/^# //g' /etc/locale.gen \
  && locale-gen

ENV LANG=en_US.UTF-8
ENV LANGUAGE=en_US:en
ENV LC_ALL=en_US.UTF-8

# libvips refuses the file formats it marks as unsafe for files from
# strangers (SVG, PDF, ImageMagick, JPEG 2000, ...), so an upload in
# one of them is never handed to that format's parser. The formats we
# accept (JPEG, PNG, WebP, TIFF, HEIC/AVIF) aren't among them. Not all
# others are blocked: GIF and libvips' text "matrix" format are still
# read before our own format check (Images.check_format) refuses them,
# so that check stays needed. libvips reads this once, when it starts,
# from the real environment (Elixir's System.put_env can't set it). On
# the Mac it's in ~/.zshenv (README, "Machine setup"). Check on the live
# machine: ArtsyNeighbor.Release.image_support/0 (with rpc).
ENV VIPS_BLOCK_UNTRUSTED=1

WORKDIR "/app"
RUN chown nobody /app

# set runner ENV
ENV MIX_ENV="prod"

# Only copy the final release from the build stage
COPY --from=builder --chown=nobody:root /app/_build/${MIX_ENV}/rel/artsy_neighbor ./

USER nobody

# If using an environment that doesn't automatically reap zombie processes, it is
# advised to add an init process such as tini via `apt-get install`
# above and adding an entrypoint. See https://github.com/krallin/tini for details
# ENTRYPOINT ["/tini", "--"]

CMD ["/app/bin/server"]
