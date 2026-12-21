#!/usr/bin/env bash
source "$(dirname "$0")/host.sh"
sudo apt-get update
sudo env DEBIAN_FRONTEND=noninteractive apt-get install -y ca-certificates openssh-client bc bison build-essential ccache curl flex g++-multilib gcc-multilib git git-lfs gnupg gperf imagemagick lib32readline-dev lib32z1-dev libelf-dev liblz4-tool libncurses-dev libncurses5 libtinfo5 libssl-dev libxml2-utils lzop python3 python-is-python3 rsync schedtool squashfs-tools tmux unzip xsltproc zip zlib1g-dev
sudo install -d -o "$(id -u)" -g "$(id -g)" "$tree" "$base/logs" "$base/artifacts"
git lfs install --skip-repo
df -h "$base"
if ! command -v repo >/dev/null; then
    if apt-cache show repo >/dev/null 2>&1; then
        sudo apt-get install -y repo
    else
        curl -fsSL https://storage.googleapis.com/git-repo-downloads/repo -o "$HOME/s3-sh/repo"
        sudo install -m 0755 "$HOME/s3-sh/repo" /usr/local/bin/repo
    fi
fi
repo --version
