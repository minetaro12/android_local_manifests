#!/usr/bin/env bash
# Guest startup only. The data disk is created blank in the VM insert request.
set -euo pipefail
disk=/dev/disk/by-id/google-s3-sh-work
target=/mnt/build
marker=/var/lib/s3-sh-work-initialized
udevadm settle --timeout=60
[[ -b $disk ]] || exit 1
mountpoint -q "$target" && exit 0
if [[ ! -e $marker ]]; then
    [[ $(blockdev --getsize64 "$disk") == 483183820800 ]] || exit 1
    signatures=$(wipefs --noheadings --output TYPE "$disk")
    [[ -z $signatures ]] || exit 1
    # Mark first so a failed format is never automatically attempted twice.
    touch "$marker"
    mkfs.ext4 -m 0 -L s3-sh-work "$disk"
fi
[[ $(blkid -s LABEL -o value "$disk") == s3-sh-work ]] || exit 1
mkdir -p "$target"
mount -t ext4 "$disk" "$target"
