#!/bin/bash
# SPDX-License-Identifier: LGPL-2.1-or-later
# Publish the image in mkosi.output as a GitHub release of M0Rf30/morfeos.
# systemd-sysupdate on installed systems reads SHA256SUMS(.gpg) and the files
# it lists from releases/latest/download/ (mkosi.profiles/github-sysupdate).
#
# Usage: tools/release.sh              stage and publish
#        tools/release.sh --stage DIR  only stage the release files into DIR
# MORFEOS_GPG_KEY overrides the signing key.
set -euo pipefail

repo=M0Rf30/morfeos
key=${MORFEOS_GPG_KEY:-00F81ADD3C72F2A5CD5C6E04698A9BA7320AF878}

if [[ ${1:-} == --stage ]]; then
    dist=$(realpath "${2:?--stage needs a directory}")
    mkdir -p "$dist"
    publish=0
fi

cd "$(dirname "$0")/../mkosi.output"

if [[ -z ${dist:-} ]]; then
    # On disk next to the image: the payload is ~4 GiB, more than a tmpfs /tmp
    # typically allows.
    dist=$(mktemp -d -p "$PWD" release.XXXXXX)
    trap 'rm -rf "$dist"' EXIT
    publish=1
fi

efi=$(ls MorfeOS_*_x86-64.efi)
version=${efi#MorfeOS_}
version=${version%_x86-64.efi}

cp "$efi" packages.txt "$dist/"
# Only what sysupdate needs: the full disk image compresses to more than
# GitHub's 2 GiB per-asset limit. Install from a local build instead.
# The /usr partition itself is close to that limit too: --ultra -22 saves ~70 MB
# over -19 on it. Its 128 MiB window is the most libzstd decoders accept by
# default, systemd-sysupdate's included.
for f in MorfeOS_"${version}"_x86-64.usr-x86-64*.raw; do
    zstd -q -f -T0 --ultra -22 "$f" -o "$dist/$f.zst"
    if (($(stat -c %s "$dist/$f.zst") >= 2 ** 31)); then
        echo "$f.zst is over GitHub's 2 GiB release asset limit" >&2
        exit 1
    fi
done

cd "$dist"
sha256sum -- MorfeOS_* >SHA256SUMS
gpg --batch --yes --local-user "$key" --detach-sign --output SHA256SUMS.gpg SHA256SUMS

if ((publish)); then
    gh release create "$version" --repo "$repo" --title "MorfeOS $version" \
        --notes "Update payload for systemd-sysupdate on installed MorfeOS systems." \
        -- *
fi
