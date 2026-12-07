# Keep Workspace files group-writable for the Space's other Services.
umask 002

# /etc/profile resets PATH for login shells (Terminals); put back the image's,
# as the Containerfile's ENV sets it.
PATH=/home/dev/.local/bin:/home/dev/.nix-profile/bin:/home/dev/.local/share/pnpm:/scratch/cargo/bin:/scratch/go/bin:/opt/cargo/bin:/opt/go/bin:/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin
export PATH

# A Terminal starts in the container's init cgroup. Join the one delegated to
# dev, so containers started from here get cgroups (and limits) of their own.
if [ "$(cat /proc/self/cgroup 2>/dev/null)" = 0::/init ] && [ -w /sys/fs/cgroup/cgroup.procs ]; then
  mkdir -p /sys/fs/cgroup/agent/terminals 2>/dev/null &&
    echo $$ >/sys/fs/cgroup/agent/terminals/cgroup.procs 2>/dev/null
fi
