FROM debian:trixie AS base

RUN apt-get update && apt-get upgrade -y && apt-get install -y \
    ca-certificates \
    build-essential \
    sudo \
    iproute2 \
    procps \
    iputils-ping \
    netcat-openbsd \
    curl \
    git \
    wget \
    desktop-file-utils \
    bash \
    perl \
    binaryen \
    python3 \
    python3-pip \
    protobuf-compiler \
    wl-clipboard \
    ripgrep \
    openssh-client \
    jq \
    ncurses-bin \
    ncurses-term \
    file \
    xz-utils \
    unzip \
    zip \
    clang \
    clangd \
    cmake \
    ninja-build \
    pkg-config \
    libgtk-3-dev \
  && rm -rf /var/lib/apt/lists/*

COPY --from=docker.io/node:24-trixie-slim /usr/local/ /usr/local/

RUN useradd -ms /bin/bash dev
USER dev:dev

RUN curl --proto '=https' --tlsv1.2 -sSf https://sh.rustup.rs | bash -s -- -y
ENV PATH="/home/dev/.cargo/bin:${PATH}"

RUN npm config set prefix '~/.local/'
RUN mkdir -p ~/.local/bin
ENV PATH="/home/dev/.local/bin:${PATH}"

FROM base AS tools-builder

RUN cargo install cargo-make
RUN cargo install mandown
WORKDIR /home/dev
RUN cargo install --locked -- gitui
RUN cargo install --locked -- zellij
RUN git clone --branch personal https://github.com/sploders101/helix-editor.git
# Build Helix for a global install at /usr/lib/helix/, mirroring the
# PKGBUILD used on the host. Baking HELIX_DEFAULT_RUNTIME in at compile
# time (upstream's recommended packager setup) makes `hx` look in
# /usr/lib/helix/runtime after ~/.config/helix/runtime, so it still works
# when ~/.config/helix is bind-mounted from a host that has no runtime/
# in its config dir anymore.
RUN cd helix-editor && HELIX_DEFAULT_RUNTIME=/usr/lib/helix/runtime cargo build --locked --release -p helix-term
RUN rm -rf /home/dev/helix-editor/runtime/grammars/sources
COPY --from=ghcr.io/astral-sh/uv:0.13.10 /uv /uvx /bin/
COPY --from=ghcr.io/astral-sh/ruff:0.17.6 /ruff /bin/
COPY --from=docker.io/golang:trixie /usr/local/go /usr/local/go
ENV PATH="/usr/local/go/bin:${PATH}"
RUN go install golang.org/x/tools/gopls@latest
RUN go install github.com/nametake/golangci-lint-langserver@latest
RUN go install github.com/bufbuild/buf/cmd/buf@latest
RUN go install google.golang.org/protobuf/cmd/protoc-gen-go@latest
RUN go install google.golang.org/grpc/cmd/protoc-gen-go-grpc@latest
RUN go install github.com/twitchtv/twirp/protoc-gen-twirp@latest
RUN go install connectrpc.com/connect/cmd/protoc-gen-connect-go@latest
RUN go install github.com/sqlc-dev/sqlc/cmd/sqlc@latest
RUN go install github.com/go-task/task/v3/cmd/task@latest
RUN go install github.com/pressly/goose/v3/cmd/goose@latest
RUN go install github.com/air-verse/air@latest

# Flutter SDK (bundles Dart 3.14.3; `dart` on PATH comes from
# flutter/bin/dart -> bin/cache/dart-sdk, which is also what Helix uses
# for `dart language-server`). x86_64 uses the pinned tarball (sha256
# verified); aarch64 has no official tarball, so clone the stable branch
# and let the tool bootstrap its artifacts (incl. Dart SDK) on first run.
RUN set -eu; \
    case "$(uname -m)" in \
      x86_64) \
        curl -fsSL -o /tmp/flutter.tar.xz https://storage.googleapis.com/flutter_infra_release/releases/stable/linux/flutter_linux_3.50.3-stable.tar.xz; \
        echo "2e33e549e2dc61593bad95296ca55da2bae072c2d84e9c010d80a982037364ce  /tmp/flutter.tar.xz" | sha256sum -c -; \
        tar -xJf /tmp/flutter.tar.xz -C /home/dev; \
        rm -f /tmp/flutter.tar.xz ;; \
      aarch64) \
        git clone --depth 1 --branch stable https://github.com/flutter/flutter.git /home/dev/flutter ;; \
      *) echo "Unsupported architecture: $(uname -m)" >&2; exit 1 ;; \
    esac; \
    /home/dev/flutter/bin/flutter --version


FROM base

USER root:root
RUN echo 'dev ALL=(ALL) NOPASSWD:ALL' >> /etc/sudoers
RUN curl -sSL https://raw.githubusercontent.com/alacritty/alacritty/master/extra/alacritty.info | tic -x -
# Helix is installed globally under /usr/lib/helix/ (copied in below);
# link it onto PATH. `helix` mirrors the PKGBUILD's /usr/bin/helix,
# `hx` preserves the name this image has always provided.
RUN ln -s /usr/lib/helix/hx /usr/local/bin/hx && ln -s /usr/lib/helix/hx /usr/local/bin/helix
RUN mkdir /app
USER dev:dev
ENV SHELL=/bin/bash
WORKDIR /app

ENV PATH="/usr/local/go/bin:/home/dev/go/bin:${PATH}"

# Install rust-analyzer
RUN rustup component add rust-analyzer

# Install devtools from npm
RUN npm i --global pyright vscode-langservers-extracted typescript typescript-language-server \
  @vue/language-server yaml-language-server@next svelte-language-server \
  dockerfile-language-server-nodejs @microsoft/compose-language-service bash-language-server \
  @ansible/ansible-language-server perlnavigator-server intelephense awk-language-server \
  emmet-ls @bufbuild/protoc-gen-es prettier

# Install opencode
RUN curl -fsSL https://opencode.ai/v2/install | bash
ENV PATH="/home/dev/.opencode/bin:${PATH}"

# Copy bin directories
COPY --from=tools-builder /bin/ruff /bin/uv /bin/uvx /usr/local/bin/
COPY --chown=dev:dev --from=tools-builder /home/dev/.cargo/bin /home/dev/.cargo/bin
COPY --chown=dev:dev --from=tools-builder /home/dev/go/bin /home/dev/go/bin
COPY --chown=dev:dev --from=docker.io/golangci/golangci-lint:v2.13.2 /usr/bin/golangci-lint /home/dev/go/bin/golangci-lint
COPY --chown=dev:dev --from=docker.io/golang:trixie /usr/local/go /usr/local/go
COPY --chown=dev:dev --from=tools-builder /home/dev/flutter /home/dev/flutter
ENV PATH="/home/dev/flutter/bin:${PATH}"

# Copy Helix binary and runtime to the global install location (see
# tools-builder). The runtime deliberately does not go under
# ~/.config/helix/: that directory is bind-mounted from the host, which
# no longer has a runtime/ there, and the mount would shadow a runtime
# copied into the image anyway.
COPY --from=tools-builder /home/dev/helix-editor/target/release/hx /usr/lib/helix/hx
COPY --from=tools-builder /home/dev/helix-editor/runtime /usr/lib/helix/runtime

# Copy Helix configs (defaults for when ~/.config/helix isn't mounted)
COPY --chown=dev:dev configs/helix/config.toml /home/dev/.config/helix/config.toml
COPY --chown=dev:dev configs/helix/languages.toml /home/dev/.config/helix/languages.toml

# Copy zellij config
COPY --chown=dev:dev configs/zellij/config.kdl /home/dev/.config/zellij/config.kdl

ENV PS1='\h:\W\$ '
