# T3 Code OS: a sandboxed, headless T3 Code Remote Environment.
# T3 Code itself is installed at run time into the home volume (docs/adr/0001).
# Layers run from least to most frequently changed, so updates pull little.

FROM docker.io/library/debian:trixie-slim

# First, so every layer of a build carries it: `just prune` finds this
# project's images by it in a store shared with other projects.
LABEL t3-code-os.build=true

ARG NODE_VERSION=26.13.0
ARG GO_VERSION=1.27.3
ARG GO_SHA256=65efbc80fdc1fa2cd2631cad5b481777a68e8725f34e89f50fc6ac714e379b40
ARG RUST_VERSION=1.99.1

SHELL ["/bin/bash", "-euo", "pipefail", "-c"]

# OS packages: dev tools, compilers, and the libraries and fonts T3's headless browser loads.
RUN apt-get update && apt-get install -y --no-install-recommends \
      bash-completion build-essential ca-certificates curl fd-find gh git jq less \
      openssh-client pkg-config procps python3 python3-venv ripgrep tini unzip wget xz-utils \
      libnss3 libglib2.0-0t64 libatk1.0-0t64 libatk-bridge2.0-0t64 libatspi2.0-0t64 \
      libdbus-1-3 libx11-6 libxcb1 libxcomposite1 libxdamage1 libxext6 libxfixes3 \
      libxrandr2 libxkbcommon0 libgbm1 libasound2t64 libexpat1 \
      fontconfig fonts-liberation fonts-noto-core fonts-noto-color-emoji \
 && ln -s /usr/bin/fdfind /usr/local/bin/fd \
 && rm -rf /var/lib/apt/lists/*

# Non-root user. The home and Workspace are volumes; see catalog/t3-code.
RUN useradd --create-home --uid 1000 --shell /bin/bash dev \
 && install -d -o dev -g dev /workspace

# Go, from the official tarball.
RUN curl -fsSLo /tmp/go.tgz "https://go.dev/dl/go${GO_VERSION}.linux-amd64.tar.gz" \
 && echo "${GO_SHA256}  /tmp/go.tgz" | sha256sum -c - \
 && tar -C /opt -xzf /tmp/go.tgz && rm /tmp/go.tgz

# Rust via rustup. The image's toolchain sits root-owned at /opt/rust, a path
# with no version in it, and nothing writes to it at run time: the entrypoint
# links it into RUSTUP_HOME in the home volume as `image`, and what a project
# pins beyond it is installed there and kept (docs/adr/0002).
RUN curl -fsSLo /tmp/rustup-init https://static.rust-lang.org/rustup/dist/x86_64-unknown-linux-gnu/rustup-init \
 && echo "$(curl -fsSL https://static.rust-lang.org/rustup/dist/x86_64-unknown-linux-gnu/rustup-init.sha256 | cut -d' ' -f1)  /tmp/rustup-init" | sha256sum -c - \
 && chmod +x /tmp/rustup-init \
 && RUSTUP_HOME=/opt/rustup CARGO_HOME=/opt/cargo /tmp/rustup-init -y --no-modify-path --profile minimal \
      --default-toolchain "${RUST_VERSION}" --component clippy,rustfmt \
 && mv "/opt/rustup/toolchains/${RUST_VERSION}-x86_64-unknown-linux-gnu" /opt/rust \
 && rm -rf /opt/rustup /tmp/rustup-init

# Node, from the official tarball, checked against its published sums.
RUN cd /tmp \
 && curl -fsSLO "https://nodejs.org/dist/v${NODE_VERSION}/node-v${NODE_VERSION}-linux-x64.tar.xz" \
 && curl -fsSL "https://nodejs.org/dist/v${NODE_VERSION}/SHASUMS256.txt" | grep " node-v${NODE_VERSION}-linux-x64.tar.xz\$" | sha256sum -c - \
 && tar -C /usr/local --strip-components=1 --no-same-owner -xJf "node-v${NODE_VERSION}-linux-x64.tar.xz" \
 && rm "node-v${NODE_VERSION}-linux-x64.tar.xz"

# pnpm. The Provider CLIs install into the home volume at run time instead,
# so T3 Code can update them in place.
RUN npm install -g --no-fund --no-audit pnpm && npm cache clean --force

# Rootless Podman for the agents' own containers (docs/adr/0003):
# newuidmap, pasta for their network, fuse-overlayfs where the kernel's
# overlay cannot be used, and sudo for the one root step at start. dev's
# subordinate IDs sit far from the Node's own users, since this container
# has no user namespace of its own. newuidmap and newgidmap carry file
# capabilities rather than setuid root: writing a namespace's map takes
# CAP_SYS_ADMIN over it, which only its owner, dev, has here.
RUN apt-get update && apt-get install -y --no-install-recommends \
      aardvark-dns acl catatonit conmon crun fuse-overlayfs fuse3 libcap2-bin netavark \
      passt podman slirp4netns sudo uidmap \
 && rm -rf /var/lib/apt/lists/* \
 && chmod 0755 /usr/bin/newuidmap /usr/bin/newgidmap \
 && setcap cap_setuid=ep /usr/bin/newuidmap \
 && setcap cap_setgid=ep /usr/bin/newgidmap \
 && echo dev:1000000000:65536 >/etc/subuid \
 && echo dev:1000000000:65536 >/etc/subgid

# Nix's release tarball, installed into the /nix volume on first start.
# Declared here, not above, so the layers before keep their cache.
ARG NIX_VERSION=2.36.0
ARG NIX_SHA256=c4d1aed088f62aa729823cffa3269e880de6ce6102fecb8909f2821eedb2f2eb
RUN install -d /opt/nix \
 && curl -fsSLo /opt/nix/nix.tar.xz "https://releases.nixos.org/nix/nix-${NIX_VERSION}/nix-${NIX_VERSION}-x86_64-linux.tar.xz" \
 && echo "${NIX_SHA256}  /opt/nix/nix.tar.xz" | sha256sum -c - \
 && install -d -o dev -g dev /nix /scratch \
 && install -d -m 700 -o dev -g dev /run/user/1000

COPY rootfs/ /
RUN chmod 0440 /etc/sudoers.d/t3-code-os && visudo -c

# Temporary files and caches go to the scratch volume, not the home volume or
# the container's root. PATH is repeated in /etc/profile.d/t3-code-os.sh.
ENV PATH=/home/dev/.local/bin:/home/dev/.nix-profile/bin:/home/dev/.local/share/pnpm:/scratch/cargo/bin:/scratch/go/bin:/opt/cargo/bin:/opt/go/bin:/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin \
    TMPDIR=/scratch/tmp \
    XDG_CACHE_HOME=/scratch/cache \
    XDG_RUNTIME_DIR=/run/user/1000 \
    RUSTUP_HOME=/home/dev/.rustup \
    CARGO_HOME=/scratch/cargo \
    GOPATH=/scratch/go \
    NPM_CONFIG_CACHE=/scratch/cache/npm \
    NPM_CONFIG_STORE_DIR=/scratch/cache/pnpm-store \
    NPM_CONFIG_PREFIX=/home/dev/.local \
    PNPM_HOME=/home/dev/.local/share/pnpm \
    NPM_CONFIG_ALLOW_SCRIPTS=@anthropic-ai/claude-code,@openai/codex \
    T3CODE_HOME=/home/dev/.t3 \
    T3CODE_HOST=0.0.0.0 \
    T3CODE_PORT=3773 \
    T3CODE_NO_BROWSER=1 \
    T3CODE_TELEMETRY_ENABLED=false \
    T3CODE_SERVER_BROWSER_SANDBOX=0 \
    T3CODE_ENVIRONMENT_MACHINE_KIND=server \
    T3CODE_CHANNEL=stable \
    T3_OS_MODE=launcher

USER dev
WORKDIR /workspace
EXPOSE 3773
ENTRYPOINT ["/usr/bin/tini", "--", "/usr/local/bin/t3-os-entrypoint"]
