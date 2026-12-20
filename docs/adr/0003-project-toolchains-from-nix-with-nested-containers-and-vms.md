# Project toolchains from Nix, with nested containers and VMs

Projects bring their own test environment instead of the image carrying every toolchain: Nix (single-user, flakes on) gives each repository its toolchain with `nix develop`, and that includes QEMU and a headless graphical session (Xvfb, a D-Bus session bus), so neither is in the image. The image adds only what Nix cannot: rootless Podman (setuid-free `newuidmap` with file capabilities, a subordinate ID range, pasta), the devices, and the volumes. The Nix store and a scratch volume (`TMPDIR`, caches, Podman's storage) are two large volumes of their own, so they survive updates and never fill the Node's container storage.

## Decisions that would surprise a later reader

- **One root step at start, through sudo.** The Node makes volume folders as root. Podman's `U` option would hand them to dev, but it re-chowns the whole tree on every start: slow over a Nix store, and it would flatten the subordinate-ID ownership of Podman's images. Instead, `t3-os-setup` chowns the two folders, not their contents, and delegates a cgroup; dev may run it, and only it, through sudo. Running the container as root and dropping privileges was rejected because Maître's Terminals run as the container's user.
- **The Space's sharing comes off `/nix` and `/scratch`.** A Node makes a Service's folders inside a Space with setgid and default ACLs (group-writable, plus Maître's file-access user), and whatever is created under them inherits that. Nix rejects group-writable store paths, and the Podman inside fails to assemble its containers there. `t3-os-setup` strips the ACLs and setgid once, while the top still carries them. Maître's Files can still read these two volumes but no longer write them. Home and Workspace keep the Space's sharing.
- **`NoNewPrivileges=false`** is required for that sudo and for `newuidmap`. `newuidmap` carries `cap_setuid` rather than setuid root: writing a namespace's map needs `CAP_SYS_ADMIN` over it, which only its owner (dev) has in a container that lacks that capability.
- **Subordinate IDs at 1000000000.** The Node runs this container without a user namespace, so nested containers' users are the Node's own user IDs; this range is far from any the Node hands out.
- **Nested containers bind this container's `/proc` and share its UTS namespace** (`containers.conf.d`): the kernel refuses a fresh `/proc` in a nested user namespace while ours has masked paths, and Podman's seccomp profile allows `sethostname` only with `CAP_SYS_ADMIN`. Unmasking `/proc` instead would make `/proc/sys` writable by this container's root, which is root on the Node.
- **`TMPDIR` is on the scratch volume, not `/tmp`.** `/tmp` is a tmpfs capped at a quarter of the Node's RAM (ADR 0002); builds, VM images and Podman's temporary layers outgrow that, so `TMPDIR` points at `/scratch/tmp`, emptied each start. `/tmp` stays for what ignores `TMPDIR`. Cargo and Go keep their homes and caches on scratch too; rustup's toolchains stay in the home volume (ADR 0002).
- **A delegated cgroup** needs `Unmask=/sys/fs/cgroup`. `t3-os-setup` moves tini to `init`, T3 Code to `agent/server`, and gives dev `agent`; Terminals (`podman exec`, which starts in `init`) move themselves into `agent/terminals` from `/etc/profile.d`.

- **Both volumes are `scratch: cache` in the Catalog entry** (Maître's decision 335). Everything in them can be made again, so a Node keeps them in the Fleet's unprotected Scratch Space, across restarts and updates. Not `temporary`: that empties the volume at every start, and `/scratch` also holds caches and the inner Podman's images. Only `/scratch/tmp` is emptied, by the entrypoint.

## Considered Options

- **Toolchains in the image**: what this replaces; every project's versions in one image, and a rebuild for each.
- **The Node's Podman socket**: rejected outright; it is root on the Node.
- **`--privileged`**: not needed; each power is a grant of its own, and nested containers and VMs are optional features of the entry.

## Consequences

- Maître supports `AddDevice=/dev/kvm`, `AddDevice=/dev/fuse` and `Unmask=/sys/fs/cgroup` (Maître ADR 0013). A container with that `Unmask` runs under the Node's `maitre_nested_container_t`, which is `container_t` plus what the Podman inside needs; the entry never names a label. The Podman inside runs with SELinux off (`selinux=false`), so its containers stay confined by this container's label. `/dev/fuse` is needed on a Node: a mergerfs Pool cannot be the kernel overlay's upper directory, so the Podman inside uses fuse-overlayfs.
- Nested containers see this container's processes in `/proc`, cannot set their own hostname, and `podman run --hostname` fails.
- `nix develop` needs the binary cache (`cache.nixos.org`) the first time a project's inputs are fetched. A flake's lock file keeps later runs offline; `nix develop nixpkgs#x` rechecks nixpkgs hourly.
- The Nix store grows until someone runs `nix store gc`.
