# Local build and smoke test. On Maître the Catalog entry runs the image.

image := "localhost/t3-code-os:dev"
name := "t3-code-os-dev"
port := "3774"

# Set by the Containerfile on every layer; marks an image as this project's.
label := "t3-code-os.build"

# Build, then remove the image the tag pointed at before and the layers only
# it used. It stays while a container or another tag still uses it; a later
# build removes it, and a failed build's layers, once nothing does.
build:
    #!/usr/bin/env bash
    set -euo pipefail
    old=$(podman image inspect --format '{{{{.Id}}' {{image}} 2>/dev/null || true)
    podman build -t {{image}} -f Containerfile .
    new=$(podman image inspect --format '{{{{.Id}}' {{image}})
    if [ -n "$old" ] && [ "$old" != "$new" ] \
      && [ "$(podman image inspect --format '{{{{len .RepoTags}}' "$old" 2>/dev/null)" = 0 ]; then
      if [ -n "$(podman ps -aq --filter ancestor="$old")" ]; then
        echo "Kept the previous image ${old:0:12}: a container still uses it (a later build or just prune removes it)"
      elif ! podman rmi "$old" >/dev/null; then
        echo "warning: could not remove the previous image ${old:0:12}; try just prune" >&2
      fi
    fi
    podman image prune -f --filter label={{label}} >/dev/null \
      || echo "warning: could not remove this project's untagged images; try just prune" >&2

# Remove this project's leftovers and nothing else's: its untagged images, and
# any localhost tag built from this Containerfile other than {{image}}.
# Images a container uses stay.
prune:
    #!/usr/bin/env bash
    set -uo pipefail
    podman image prune -f --filter label={{label}} \
      || echo "warning: could not prune untagged images" >&2
    podman images --filter label={{label}} --format '{{{{.Repository}}:{{{{.Tag}}' \
      | grep '^localhost/' | grep -v ':<none>$' | grep -vxF '{{image}}' \
      | while read -r ref; do
          podman rmi "$ref" || echo "warning: could not remove $ref" >&2
        done
    exit 0

# Host folders stand in for the Node's root-made volume folders, and rootless
# Podman here has only 65536 IDs, so dev's subordinate range is narrowed.
# Run like Maître does, with Containers and VMs on and /tmp in memory, on
# loopback only.
run: build
    podman volume create --ignore {{name}}-home
    mkdir -p .scratch/workspace .scratch/nix .scratch/scratch
    echo dev:10000:55536 > .scratch/subid
    podman run -d --name {{name}} --shm-size 1g \
      --tmpfs /tmp:rw,exec,nosuid,nodev,mode=1777,size=25% \
      --device /dev/net/tun --device /dev/fuse --device /dev/kvm \
      --security-opt unmask=/sys/fs/cgroup \
      -p 127.0.0.1:{{port}}:3773 \
      -v {{name}}-home:/home/dev:Z,U \
      -v ./.scratch/workspace:/workspace:Z \
      -v ./.scratch/nix:/nix:Z -v ./.scratch/scratch:/scratch:Z \
      -v ./.scratch/subid:/etc/subuid:ro,Z -v ./.scratch/subid:/etc/subgid:ro,Z \
      {{image}}
    @echo "Served at http://127.0.0.1:{{port}}; just pair or just connect once it is up (just logs)"

logs:
    podman logs -f {{name}}

shell:
    podman exec -it {{name}} bash -l

# The link names the container's address: open it at http://127.0.0.1:{{port}} instead.
pair:
    podman exec {{name}} t3 pair

# Account Link; restart with `podman restart {{name}}` once approved.
connect:
    podman exec -it {{name}} t3 connect link --headless

stop:
    podman rm -f {{name}}

# Home holds T3 state and Provider Logins.
# Remove the container, its home volume, the Nix store and scratch.
reset: stop
    podman volume rm -f {{name}}-home
    podman unshare rm -rf .scratch/nix .scratch/scratch
