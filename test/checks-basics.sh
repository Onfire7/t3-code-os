#!/bin/bash
# Nix, rootless Podman, devices and disks. Run as dev in a Terminal on the
# Service, or in `just shell`: bash -l < test/checks-basics.sh
set -u
h() { printf '\n===== %s\n' "$*"; }

h "whoami, cgroup"
id; cat /proc/self/cgroup

h "1. nix develop nixpkgs#hello -c hello (first run)"
time (nix develop nixpkgs#hello -c hello 2>"$TMPDIR/nix1.err")
echo "store paths fetched: $(grep -c "copying path" "$TMPDIR/nix1.err")"
h "1. second run"
time (nix develop nixpkgs#hello -c hello 2>"$TMPDIR/nix2.err")
echo "store paths fetched: $(grep -c "copying path" "$TMPDIR/nix2.err")"; cat "$TMPDIR/nix2.err"
h "1. second run, offline"
nix develop --offline nixpkgs#hello -c hello

h "1b. a sandboxed build"
nix build --no-link --print-out-paths --impure --expr \
  'derivation { name = "sandbox-check"; system = builtins.currentSystem; builder = "/bin/sh"; args = ["-c" "echo ok > $out"]; }' 2>&1 | tail -2
nix config show sandbox

h "2. podman run --rm docker.io/library/alpine true (rootless)"
podman run --rm docker.io/library/alpine true; echo "exit=$?"
podman info --format 'rootless={{.Host.Security.Rootless}} graphroot={{.Store.GraphRoot}} driver={{.Store.GraphDriverName}} network={{.Host.RootlessNetworkCmd}}'
podman run --rm --memory 64m docker.io/library/alpine sh -c 'echo "memory.max in container: $(cat /sys/fs/cgroup/memory.max)"; cat /proc/self/uid_map'

h "3. /dev/kvm, /dev/fuse"
ls -l /dev/kvm /dev/fuse
python3 - <<'EOF'
import fcntl, os
fd = os.open("/dev/kvm", os.O_RDWR)
print("opened /dev/kvm as uid", os.getuid(), "; KVM_GET_API_VERSION =", fcntl.ioctl(fd, 0xAE00))
os.close(fd)
fd = os.open("/dev/fuse", os.O_RDWR); print("opened /dev/fuse"); os.close(fd)
EOF

h "5. TMPDIR and disks"
echo "TMPDIR=$TMPDIR XDG_CACHE_HOME=$XDG_CACHE_HOME CARGO_HOME=$CARGO_HOME GOPATH=$GOPATH"
df -h / /nix /scratch /home/dev /workspace
du -sh /nix/store /scratch/containers /scratch/cache 2>/dev/null
