#!/usr/bin/env bash
source "$(dirname "$0")/local.sh"
out="$workspace/roms/s3-sh/chatgpt/generated/builds"
mkdir -p "$out"
if [[ ${1:-} == logs ]]; then
    rsync -a "$BUILD_HOST:/mnt/build/logs/" "$out/logs/"
    exit
fi
id=${1:?Pass the build ID printed by build-recovery.sh or logs}
[[ $id =~ ^[0-9]{8}-[0-9]{6}$ ]] || exit 2
mkdir -p "$out/$id"
cd "$out/$id"
rsync -ac "$BUILD_HOST:/mnt/build/artifacts/$id/" ./
sha256sum -c SHA256SUMS
python3 "$device/tools/boot.py" check boot.img
