# Local build and smoke test. On Maître the Catalog entry runs the image.

image := "localhost/t3-code-os:dev"
name := "t3-code-os-dev"
port := "3774"

build:
    podman build -t {{image}} -f Containerfile .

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
