#!/usr/bin/env bash
source "$(dirname "$0")/host.sh"
cd "$tree"
# The unpublished device tree is staged separately after upstream sync.
export GIT_AUTHOR_NAME='S3-SH Builder' GIT_AUTHOR_EMAIL='builder@localhost'
export GIT_COMMITTER_NAME="$GIT_AUTHOR_NAME" GIT_COMMITTER_EMAIL="$GIT_AUTHOR_EMAIL"
export GIT_TERMINAL_PROMPT=0
export GIT_CONFIG_COUNT=2 GIT_CONFIG_KEY_0=user.name GIT_CONFIG_VALUE_0="$GIT_AUTHOR_NAME"
export GIT_CONFIG_KEY_1=user.email GIT_CONFIG_VALUE_1="$GIT_AUTHOR_EMAIL"
repo init -u https://github.com/LineageOS/android.git -b lineage-18.1 --depth=1 --no-clone-bundle
repo sync -c -j"${SYNC_JOBS:-6}" --no-tags --no-clone-bundle 2>&1 | tee -a "$base/logs/sync.log"
