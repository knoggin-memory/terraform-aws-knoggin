#!/bin/sh
# SPDX-License-Identifier: Apache-2.0
#
# Installs Terraform or OpenTofu at a version named in ci/pins.env, checked against its
# SHA-256 there, into $RUNNER_TEMP/bin (or ./.tools/bin) and puts that on the job's PATH.
# Linux amd64 only.
#
# Usage: scripts/install-tool.sh <terraform|tofu> <newest|floor>
set -eu

cd "$(dirname "$0")/.."
# shellcheck source=ci/pins.env
. ./ci/pins.env

case "$1:$2" in
    (terraform:newest) version=$TERRAFORM_NEWEST sum=$TERRAFORM_NEWEST_SHA256 ;;
    (terraform:floor) version=$TERRAFORM_FLOOR sum=$TERRAFORM_FLOOR_SHA256 ;;
    (tofu:newest) version=$TOFU_NEWEST sum=$TOFU_NEWEST_SHA256 ;;
    (tofu:floor) version=$TOFU_FLOOR sum=$TOFU_FLOOR_SHA256 ;;
    (*) echo "usage: scripts/install-tool.sh <terraform|tofu> <newest|floor>" >&2; exit 2 ;;
esac

base="${RUNNER_TEMP:-$PWD/.tools}"
bin="$base/bin"
mkdir -p "$bin"
if [ "$1" = terraform ]; then
    url="https://releases.hashicorp.com/terraform/$version/terraform_${version}_linux_amd64.zip"
else
    url="https://github.com/opentofu/opentofu/releases/download/v$version/tofu_${version}_linux_amd64.tar.gz"
fi
file="$base/${url##*/}"
curl -fsSL --retry 3 -o "$file" "$url"
echo "$sum  $file" | sha256sum -c -
if [ "$1" = terraform ]; then
    unzip -o -q "$file" terraform -d "$bin"
else
    tar -xzf "$file" -C "$bin" tofu
fi
[ -n "${GITHUB_PATH:-}" ] && echo "$bin" >> "$GITHUB_PATH"
"$bin/$1" version
