# Read-only SSH preflight. cloud-init can finish before the GCE startup script.
set -e
timeout 150 cloud-init status --wait || { rc=$?; [ "$rc" = 2 ] || exit "$rc"; }
disk=/dev/disk/by-id/google-s3-sh-work
target=/mnt/build
echo "Waiting for $disk on $target"
for attempt in $(seq 1 46); do
    actual=$(findmnt -nro SOURCE -M "$target" || true)
    expected=$(readlink -f "$disk" || true)
    if [ -n "$actual" ] && [ -b "$disk" ]; then
        if [ "$actual" != "$expected" ]; then
            echo "Unexpected mount: $actual (expected $expected)" >&2
            exit 1
        fi
        findmnt -M "$target"
        df -h "$target"
        break
    fi
    if [ "$attempt" = 46 ]; then
        echo "Work disk not ready: expected=$expected actual=$actual" >&2
        lsblk -o NAME,SIZE,FSTYPE,LABEL,MOUNTPOINT
        systemctl is-active google-startup-scripts.service || true
        exit 1
    fi
    sleep 2
done
