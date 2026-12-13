FROM alpine:latest AS base

RUN apk update && apk upgrade \
  && apk add --no-cache \
    build-base \
    sudo \
    iproute2 \
    procps \
    iputils \
    netcat-openbsd \
    curl \
    git \
    wget \
    desktop-file-utils \
    bash \
    perl \
    nodejs \
    npm \
    binaryen \
    python3 \
    py3-pip \
    protobuf-c \
    wl-clipboard

RUN adduser -D -h /home/dev -s /bin/sh dev
USER dev:dev

RUN curl --proto '=https' --tlsv1.2 -sSf https://sh.rustup.rs | bash -s -- -y
ENV PATH="/home/dev/.cargo/bin:${PATH}"

RUN npm config set prefix '~/.local/'
RUN mkdir -p ~/.local/bin
ENV PATH="/home/dev/.local/bin:${PATH}"

FROM base AS tools-builder

RUN cargo install cargo-make
RUN cargo install mandown
USER root:root
RUN apk add --no-cache cmake
USER dev:dev
WORKDIR /home/dev
RUN cargo install --locked -- gitui
RUN cargo install --locked -- zellij
RUN git clone --branch personal https://github.com/sploders101/helix-editor.git
RUN cd helix-editor && cargo install --path helix-term --locked
RUN rm -rf runtime/grammars/sources
COPY --from=ghcr.io/astral-sh/uv:0.13.10 /uv /uvx /bin/
COPY --from=ghcr.io/astral-sh/ruff:0.17.6 /ruff /bin/
COPY --from=golang:alpine /usr/local/go /usr/local/go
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


FROM base

USER root:root
RUN echo 'dev ALL=(ALL) NOPASSWD:ALL' >> /etc/sudoers
RUN apk add --no-cache ncurses ripgrep openssh-client jq
RUN curl -sSL https://raw.githubusercontent.com/alacritty/alacritty/master/extra/alacritty.info | tic -x -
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
COPY --chown=dev:dev --from=tools-builder /home/dev/.cargo/bin /home/dev/.cargo/bin
COPY --chown=dev:dev --from=tools-builder /home/dev/go/bin /home/dev/go/bin
COPY --chown=dev:dev --from=golangci/golangci-lint:v2.13.2 /usr/bin/golangci-lint /home/dev/go/bin/golangci-lint
COPY --chown=dev:dev --from=golang:alpine /usr/local/go /usr/local/go

# Copy Helix configs
COPY --chown=dev:dev --from=tools-builder /home/dev/helix-editor/runtime /home/dev/.config/helix/runtime
COPY --chown=dev:dev configs/helix/config.toml /home/dev/.config/helix/config.toml
COPY --chown=dev:dev configs/helix/languages.toml /home/dev/.config/helix/languages.toml

# Copy zellij config
COPY --chown=dev:dev configs/zellij/config.kdl /home/dev/.config/zellij/config.kdl

ENV PS1='\h:\W\$ '
