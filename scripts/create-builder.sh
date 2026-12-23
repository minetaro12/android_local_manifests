#!/usr/bin/env bash
# Single approved first launch. Never start, replace or delete existing resources.
set -euo pipefail
umask 077
project=gen-lang-client-0781928415
zone=us-west4-a
vm=s3-sh-builder
here=$(cd "$(dirname "$0")" && pwd)
out="$here/../../roms/s3-sh/chatgpt/generated"
mkdir -p "$out"
if [[ -e "$out/builder-created.json" ]]; then
    echo 'A previous creation was recorded. No new request sent.' >&2
    exit 1
fi
export CLOUDSDK_CORE_DISABLE_FILE_LOGGING=true CLOUDSDK_COMPONENT_MANAGER_DISABLE_UPDATE_CHECK=true
[[ $(gcloud config get-value project) == "$project" ]] || {
    echo "Active project does not match $project" >&2
    exit 1
}
flags=(--project="$project" --zone="$zone" --quiet)
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
# The VM name and both disk names are fixed. This is a single insert, not a start.
gcloud compute instances create "$vm" "${flags[@]}" \
    --machine-type=e2-standard-8 --provisioning-model=SPOT \
    --instance-termination-action=STOP --max-run-duration=12h \
    --maintenance-policy=TERMINATE --no-restart-on-failure \
    --image-project=ubuntu-os-cloud --image-family=ubuntu-2204-lts \
    --boot-disk-type=pd-balanced --boot-disk-size=30GB --no-boot-disk-auto-delete \
    --create-disk=name=s3-sh-work,device-name=s3-sh-work,type=pd-balanced,size=450GB,auto-delete=no \
    --no-service-account --no-scopes --network=default \
    --metadata-from-file=startup-script="$here/mount-work-disk.sh" \
    --format='json(name,status,zone,id)' > "$tmp/created.json"
cp "$tmp/created.json" "$out/builder-created.json"
cat "$out/builder-created.json"
gcloud compute instances describe "$vm" "${flags[@]}" \
    --format='json(name,status,zone,machineType,scheduling,disks.deviceName,disks.diskSizeGb,disks.autoDelete)' \
    | tee "$out/builder-status.json"
echo "SSH: gcloud compute ssh $vm --project=$project --zone=$zone"
echo "Stop: gcloud compute instances stop $vm --project=$project --zone=$zone"
