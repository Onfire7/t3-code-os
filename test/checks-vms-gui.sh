#!/bin/bash
# VMs under KVM and their network, and a GTK window in a headless session.
# Run as dev after checks-basics.sh: bash -l < test/checks-vms-gui.sh
set -u
h() { printf '\n===== %s\n' "$*"; }
W=/scratch/vmtest; mkdir -p "$W"; cd "$W"

h "1. nix develop gives the project's toolchain; nix shell puts hello itself on PATH"
nix develop nixpkgs#hello -c sh -c 'echo "in hello'"'"'s dev shell: $(command -v gcc)"'
nix shell nixpkgs#hello -c hello 2>"$TMPDIR/shell.err"; echo "fetched: $(grep -c 'copying path' "$TMPDIR/shell.err")"
nix shell nixpkgs#hello -c hello 2>"$TMPDIR/shell2.err"; echo "fetched on second run: $(grep -c 'copying path' "$TMPDIR/shell2.err")"

h "4. qemu-system-x86_64 -accel kvm -nographic boots CirrOS"
[ -f cirros.img ] || curl -fsSLo cirros.img https://github.com/cirros-dev/cirros/releases/download/0.6.3/cirros-0.6.3-x86_64-disk.img
nix shell nixpkgs#qemu_kvm nixpkgs#cdrkit -c bash <<'VM'
h() { printf '\n===== %s\n' "$*"; }
qemu-system-x86_64 --version | head -1
mkdir -p seed0 && echo '{"instance-id": "vm0"}' >seed0/meta-data && printf '#!/bin/sh\n' >seed0/user-data
genisoimage -quiet -output seed0.iso -volid cidata -joliet -rock seed0/user-data seed0/meta-data
start=$(date +%s)
timeout 120 qemu-system-x86_64 -accel kvm -cpu host -m 256 -nographic \
  -drive file=cirros.img,if=virtio,snapshot=on -drive file=seed0.iso,if=virtio,media=cdrom </dev/null >boot.log 2>&1 &
until grep -q "login:" boot.log 2>/dev/null; do sleep 1; [ $(( $(date +%s) - start )) -gt 120 ] && break; done
echo "reached the login prompt after $(( $(date +%s) - start ))s:"
grep -a -E "Linux version|KVM|login:" boot.log | head -4
pkill -f "seed0.iso" || true; wait

h "4b. two VMs: each reaches the container, the container reaches them, they reach each other"
echo "hello from the container" >from-container.txt
python3 -m http.server 8000 --bind 127.0.0.1 >/dev/null 2>&1 & web=$!
for n in 1 2; do
  other=$((3 - n)); mkdir -p seed$n
  printf '{"instance-id": "vm%s"}\n' $n >seed$n/meta-data
  cat >seed$n/user-data <<EOF
#!/bin/sh
ip link set eth1 up; ip addr add 192.168.77.$n/24 dev eth1
for i in 1 2 3 4 5 6 7 8 9 10; do got=\$(wget -qO- http://10.0.2.2:8000/from-container.txt) && break; sleep 2; done; echo "VM$n got from the container (try \$i): \$got" >/dev/console
sleep 8; echo "VM$n ping VM$other: \$(ping -c 3 192.168.77.$other | tail -1)" >/dev/console
EOF
  genisoimage -quiet -output seed$n.iso -volid cidata -joliet -rock seed$n/user-data seed$n/meta-data
  me=$((5000 + n)); peer=$((5000 + other))
  qemu-system-x86_64 -accel kvm -cpu host -m 256 -display none -serial file:vm$n.log \
    -drive file=cirros.img,if=virtio,snapshot=on -drive file=seed$n.iso,if=virtio,media=cdrom \
    -netdev user,id=u,hostfwd=tcp:127.0.0.1:220$n-:22 -device virtio-net-pci,netdev=u \
    -netdev dgram,id=l,local.type=inet,local.host=127.0.0.1,local.port=$me,remote.type=inet,remote.host=127.0.0.1,remote.port=$peer \
    -device virtio-net-pci,netdev=l,mac=52:54:00:77:00:0$n &
done
start=$(date +%s)
until [ "$(grep -a -c 'ping VM' vm1.log vm2.log 2>/dev/null | awk -F: '{s+=$2} END {print s}')" = 2 ]; do
  sleep 2; [ $(( $(date +%s) - start )) -gt 240 ] && break
done
grep -a -h -E "^VM[12] " vm1.log vm2.log
for n in 1 2; do echo "container -> VM$n ssh: $(timeout 5 bash -c "exec 3<>/dev/tcp/127.0.0.1/220$n; head -c 21 <&3")"; done
pkill -f "seed[12].iso" || true; kill $web; wait 2>/dev/null
VM

h "6. a GTK window in a headless X session with a D-Bus session bus"
nix shell nixpkgs#xvfb-run nixpkgs#dbus nixpkgs#zenity nixpkgs#xdotool nixpkgs#xwd nixpkgs#netpbm -c \
  sh -c 'xvfb-run -a -s "-screen 0 640x400x24" dbus-run-session --config-file="$(dirname "$(readlink -f "$(command -v dbus-daemon)")")/../share/dbus-1/session.conf" -- "$@"' _ sh -c '
    echo "DBUS_SESSION_BUS_ADDRESS=$DBUS_SESSION_BUS_ADDRESS DISPLAY=$DISPLAY"
    zenity --info --text "GTK on Xvfb in t3-code-os" --timeout=6 2>"$TMPDIR/zenity.err" & z=$!
    sleep 4
    echo "windows: $(xdotool search --onlyvisible --name "." getwindowname %@ 2>/dev/null | tr "\n" ";")"
    xwd -root -silent | xwdtopnm 2>/dev/null | pnmtopng >/scratch/vmtest/gtk.png
    wait $z; echo "zenity exit=$? (5 = closed by its timeout)"'
