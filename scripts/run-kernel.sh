#!/usr/bin/env bash
# Single approved run. --check never contacts GCP or executes kernel source.
set -euo pipefail
umask 077
here=$(cd "$(dirname "$0")" && pwd)
root=$(cd "$here/../.." && pwd)
gen=$root/roms/s3-sh/chatgpt/generated
prev=${2:-20261221-121858}
[[ ${1:-} =~ ^--(check|start)$ && $prev =~ ^[0-9]{8}-[0-9]{6}$ && $# -le 2 ]] ||
    { echo "Usage: $0 --check|--start [previous stopped session ID]"; exit 2; }
src=$root/S3_S2014.tar.gz
echo "d37792b6032fa3aa4820ee1346f7130c9a204d8de0e12d2ef45719210d1df1ba  $src" | sha256sum -c -
test -s "$gen/phase5/kernel.config"
test -s "$gen/builder-created.json"
grep -qx TERMINATED "$gen/builds/$prev/final-status.txt"
test ! -e "$gen/system-retry-after-$prev/start-requested" || { echo 'Start already requested'; exit 1; }
for file in build-kernel.sh run-kernel.sh; do bash -n "$here/$file"; done
python3 - "$gen/builds/$prev/instance.json" "$gen/builder-created.json" "$here" <<'PY'
import json,sys,runpy
from pathlib import Path
vm,ref,here=sys.argv[1:]
m=runpy.run_path(str(Path(here)/'start-system-builder.py'))
m['check'](json.load(open(vm)),'RUNNING',{m['TARGET']},json.load(open(ref))[0]['id'])
compile((Path(here)/'check-kernel.py').read_text(),'check-kernel.py','exec')
PY
stock=$root/android_device_sharp_rome_sprout/prebuilt/kernel.gz-dtb
python3 "$here/check-kernel.py" --stock-dtb "$stock"
echo 'Local preflight OK. VM not started yet.'
[[ $1 == --start ]] || exit 0
id=$(date -u +%Y%m%d-%H%M%S)
out=$gen/builds/$id
mkdir "$out"
echo "Kernel session: $out"
exec > >(tee "$out/session.log") 2>&1
vm=s3-sh-builder
flags=(--project=gen-lang-client-0781928415 --zone=us-west4-a --quiet)
marker=$gen/system-retry-after-$prev/start-requested
describe() {
    gcloud compute instances describe "$vm" "${flags[@]}" --format='json(id,name,status,zone,machineType,scheduling,disks,terminationTimestamp,lastStartTimestamp)'
}
finish() {
    rc=$?
    trap - EXIT
    if [[ -e "$marker" ]]; then
        describe >"$out/last.json"
        state=$(python3 - "$gen/builder-created.json" "$out/last.json" <<'PY'
import sys,json
ref,vm=[json.load(open(f)) for f in sys.argv[1:]]
if vm['id']!=ref[0]['id']: sys.exit('VM id mismatch')
print(vm['status'])
PY
)
        if [[ $state == RUNNING ]]; then
            gcloud compute instances stop "$vm" "${flags[@]}"
        fi
        gcloud compute instances describe "$vm" "${flags[@]}" --format='value(status)' | tee "$out/final-status.txt"
        grep -qx TERMINATED "$out/final-status.txt" || exit 1
    fi
    exit "$rc"
}
exec 8>"$gen/kernel-run.lock"
flock -n 8 || exit 75
test ! -e "$marker"
python3 "$here/check-kernel.py" --stock-dtb "$stock" "$out/stock.dtb"
trap finish EXIT
"$here/start-system-builder.py" --after "$prev"
describe >"$out/instance.json"
remote() {
    gcloud compute ssh "$vm" "${flags[@]}" --ssh-flag=-T --ssh-flag=-oServerAliveInterval=30 --command="$1"
}
work=/mnt/build/kernel-$id
# The disk root belongs to root. Give the SSH user only this fresh directory.
remote "set -e
mountpoint -q /mnt/build
command -v systemd-run
umask 077
sudo -n mkdir -m 0700 -- '$work'
sudo -n chown \"\$(id -u):\$(id -g)\" -- '$work'
test -O '$work' && test -w '$work' || exit 1
mkdir '$work/results'"
gcloud compute scp "${flags[@]}" "$src" "$out/stock.dtb" "$here/build-kernel.sh" "$here/check-kernel.py" "$vm:$work/"
gcloud compute scp "${flags[@]}" "$gen/phase5/kernel.config" "$vm:$work/stock.config"
status=0
remote "set -e; cd '$work'; exec 9>~/s3-sh/build.lock; flock -n 9 || exit 75
sudo -n systemd-run --quiet --wait --pipe --collect --uid=\$(id -u) --gid=\$(id -g) --working-directory='$work' \
  -p PrivateNetwork=yes -p PrivateTmp=yes -p ProtectHome=yes -p ProtectSystem=strict \
  -p ReadWritePaths='$work' -p NoNewPrivileges=yes -p RuntimeMaxSec=5400 \
  /bin/bash '$work/build-kernel.sh'" 2>&1 | tee "$out/remote.log" || status=$?
if ((status)); then
    echo "Remote kernel build failed ($status). See $out/remote.log"
    exit "$status"
fi
gcloud compute scp "${flags[@]}" "$vm:$work/results/SHA256SUMS" "$out/"
files=()
for f in Image.gz-dtb kernel.config config.diff Module.symvers kernel.release signing_key.x509 modules.tar.gz check.log; do
    files+=("$vm:$work/results/$f")
done
gcloud compute scp "${flags[@]}" "${files[@]}" "$out/"
(cd "$out"
sha256sum Image.gz-dtb kernel.config config.diff Module.symvers kernel.release signing_key.x509 modules.tar.gz check.log | cmp - SHA256SUMS
python3 "$here/check-kernel.py" .)
echo "Verified kernel artifacts: $out"
