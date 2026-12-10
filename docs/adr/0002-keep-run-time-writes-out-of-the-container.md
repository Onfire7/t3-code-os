# Keep run-time writes out of the container

Whatever is written outside a volume lands in the container's writable layer. On a Node that layer sits in the image store, on a system partition shared with every Service's image, and it is discarded whenever the container is recreated. On the production Node it grew by 2 GiB in two days and filled that partition: `/tmp` held 0.9 GiB at rest and up to 4 GB more in bursts, and rustup had added 1.1 GiB to `/opt/rustup`. So `/tmp` is a tmpfs, and rustup's home is `/home/dev/.rustup`, in the home volume, where a toolchain is downloaded once and outlasts the container. The image's own Rust toolchain stays in the image, root-owned at `/opt/rust`; the entrypoint links it into rustup's home as the toolchain `image` and makes it the default.

This reverses the first choice, which was recorded only as a Containerfile comment: `RUSTUP_HOME=/opt/rustup`, writable by dev, its additions lasting until the container was recreated.

## Decisions that would surprise a later reader

- **`/tmp` is capped at a quarter of the Node's RAM, not at a size.** A tmpfs is memory, and killing processes does not give back what a full one holds. Production's peak was about 5 GB. A fixed cap that clears it, 8 GiB say, is all the memory of a small Node, and the Catalog entry is installed on Nodes of any size. `size=25%` is half of Podman's default on every Node: 4 GiB of 16, 8 of 32, 29 of production's 118. On a Node under about 20 GiB that is less than production's peak, so heavy agent work there can get "No space left on device" in `/tmp`. That was preferred to a Node out of memory, and the Node's owner can change the line for their Service with a Maître override.
- **`%%` in the Catalog entry.** Quadlet copies the value into the unit's `ExecStart`, where systemd reads `%` as a specifier. The justfile runs Podman directly and has one `%`.
- **`exec` is spelled out.** Agents build and run binaries in `/tmp`; `go test` and `go run` do. Podman's manual says a tmpfs defaults to `noexec`; Podman 6.2.1 mounted it without. The entry does not depend on either.
- **The image's toolchain is linked, not copied into the home volume.** `/opt/rust` has no version in its path and the link is made on every start, so a new `RUST_VERSION` reaches an existing home volume with nothing to migrate. A copy would need replacing at each bump and reconciling with whatever was added to it. The name is `image` because rustup refuses a version as the name of a linked toolchain.
- **The default is set only when there is none**, so a `rustup default` made in a Terminal is kept.

## Considered Options

- **`TMPDIR` on a volume.** Only moves programs that honour it; `/tmp` itself stays in the layer for everything that names it.
- **Podman's default size, half the RAM.** Twice the exposure, with no measurement asking for it.
- **Copy the image's toolchain into the home volume on first start.** It would take components, but costs its size twice and makes every `RUST_VERSION` bump a migration.

## Consequences

- `/tmp` is emptied by every restart, not only when the container is recreated, and what it holds counts as this Service's memory.
- Nothing ages files out of `/tmp`. A container left running for weeks keeps what its agents leave there (Claude Code's scratch files were 658 MiB after 43 hours) until a restart; a full `/tmp` fails writes.
- `rustup component add` and `rustup target add` refuse the `image` toolchain. A rustup-managed toolchain takes them, and a project that pins a version, even the image's own, downloads it into the home volume once.
- An existing home volume has no `~/.rustup`, so its next start links `image` as a new one does. Toolchains added under `/opt/rustup` were in the old container and go with it.
- `/opt` is root-owned throughout: a leftover `RUSTUP_HOME=/opt/rustup` fails with "Permission denied" instead of filling the layer again.
- The home volume grows with each toolchain installed, until `rustup toolchain uninstall`.
