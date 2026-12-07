<img src="assets/icon.svg" width="64" height="64" alt="">

# T3 Code OS

A sandboxed, headless [T3 Code](https://t3.codes) Remote Environment, packaged
as a container for a [Maître](https://github.com/Onfire7/maitre-de-serveur)
Node. Pair the desktop app, app.t3.codes or a browser with it; Claude Code and
Codex then work inside the container, never on the host.

Vocabulary is in [GLOSSARY.md](GLOSSARY.md); decisions in [docs/adr](docs/adr).

## What's in the image

`debian:trixie-slim` (amd64) with git, gh, ripgrep, fd, jq, curl, ssh,
build-essential, Python 3, Node LTS + pnpm, Rust (rustup, clippy, rustfmt),
Go, and the libraries and fonts for T3's headless browser. It runs as `dev`
(uid 1000).

Anything else a project needs comes from Nix
([ADR 0003](docs/adr/0003-project-toolchains-from-nix-with-nested-containers-and-vms.md)):
`nix develop` in a repository with a `flake.nix`, or `nix shell nixpkgs#qemu_kvm`
and the like. That includes QEMU and a headless graphical session:

```sh
nix shell nixpkgs#xvfb-run nixpkgs#dbus -c sh -c \
  'xvfb-run -a dbus-run-session --config-file="$(dirname "$(readlink -f "$(command -v dbus-daemon)")")/../share/dbus-1/session.conf" -- your-gtk-tests'
```

Nested Containers run with rootless `podman`, and VMs with `/dev/kvm`, when
the Service has those features on. The Node's own Podman is out of reach.

T3 Code and the Provider CLIs are **not** in the image. On first start the
entrypoint installs T3 Code with `install.sh` into `/home/dev/.t3`, and
Claude Code and Codex with npm into `/home/dev/.local`, then runs T3 under its
own service launcher. T3 Code updates itself in place on its Channel and
updates the Provider CLIs where they are installed
([ADR 0001](docs/adr/0001-install-t3-code-at-run-time.md)). Set
`T3_OS_MODE=serve` to fall back to reinstalling on each start and running
`t3 serve` instead.

| Path         | Holds                                                              |
| ------------ | ------------------------------------------------------------------ |
| `/home/dev`  | T3 state, Provider Logins, Account Link and its tunnel, and what rustup and npm install |
| `/workspace` | projects; a Space folder on Maître, group-writable                 |
| `/nix`       | the Nix store: every Project Toolchain |
| `/scratch`   | `TMPDIR` (emptied each start), caches, Cargo, Go, Podman's storage |
| `/tmp`       | temporary files, in memory: up to a quarter of the Node's RAM, emptied by a restart |

Nothing is meant to be written anywhere else at run time: that would land in
the container itself, which is kept with the Node's images and discarded on
every update
([ADR 0002](docs/adr/0002-keep-run-time-writes-out-of-the-container.md)).

Rust's toolchain in the image is `image` to rustup, and the default. It takes
no components or targets: for those, or for a version a project pins, rustup
downloads a toolchain into the home volume once, as with
`rustup toolchain install stable --target wasm32-unknown-unknown`.

## First-time setup

Run these in a Terminal on the Service, from the Console. T3 Code no longer
prints a pairing link in the Logs.

1. **Account Link.** `t3 connect link --headless`: accept the relay client
   (`cloudflared`) download, approve the code at accounts.t3.codes, then
   restart the Service. On start T3 links the environment and runs its tunnel;
   it then shows up in the desktop app and app.t3.codes wherever you are
   signed in to T3. `t3 connect status` checks it from inside.
2. **Or pair without an account.** `t3 pair`, then open its link with the
   Service's `.local` or `ts.net` name in place of its 10.90.x.x address,
   keeping everything from `/pair` on.
3. **Provider Login.** `claude`, then `/login`; and `codex login --device-auth`.
   T3 Code's own terminal works as well once a device is connected.

## Releasing

Push a `vX.Y.Z` tag: CI publishes `ghcr.io/onfire7/t3-code-os:X.Y.Z` (and
`X.Y`, `X`). Then pin the tag's digest in `catalog/t3-code/manifest.yaml` and
copy the entry to `maitre-catalog/entries/t3-code/`. A weekly run rebuilds the
latest tag for Debian patches; the Catalog's `catalog outdated` job repins it.

## Local testing

```sh
just run    # build, then serve on http://127.0.0.1:3774
just logs   # the pairing link
just reset  # remove the container and its home volume
```
