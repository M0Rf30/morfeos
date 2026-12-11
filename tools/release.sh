#!/bin/bash
# SPDX-License-Identifier: LGPL-2.1-or-later
# Publish the image in mkosi.output as a GitHub release of M0Rf30/morfeos.
# systemd-sysupdate on installed systems reads SHA256SUMS(.gpg) and the files
# it lists from releases/download/sysupdate/ (mkosi.profiles/github-sysupdate):
# a rolling release that always holds the current and the previous version, so a
# release published mid-download never 404s the files of an update in progress.
# The per-version releases stay for ChangeLog= and for older systems that still
# read releases/latest/download/.
#
# Usage: tools/release.sh              stage and publish
#        tools/release.sh --stage DIR  only stage the release files into DIR
# MORFEOS_GPG_KEY overrides the signing key.
set -euo pipefail

repo=M0Rf30/morfeos
rolling=sysupdate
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
    # Notes: what changed since the latest release, from the packages.txt of
    # both (pacman's name-version-release entries plus the commit line). The
    # sysupdate transfers link here through ChangeLog=.
    notes=$(mktemp -p "$PWD/..")
    trap 'rm -rf "$dist" "$notes"' EXIT
    {
        echo "Update payload for systemd-sysupdate on installed MorfeOS systems."
        if previous=$(gh release download --repo "$repo" --pattern packages.txt --output - 2>/dev/null); then
            changes=$(diff <(echo "$previous") packages.txt | sed -n 's/^< /- /p; s/^> /+ /p' || true)
            printf '\nChanges since the previous release:\n\n```diff\n%s\n```\n' "${changes:-(none)}"
        fi
    } >"$notes"
    gh release create "$version" --repo "$repo" --title "MorfeOS $version" \
        --notes-file "$notes" \
        -- *
fi

if ((publish)); then
    # Rolling release: new assets first, then the combined manifest, then drop
    # what the manifest no longer lists, so every manifest a client can fetch
    # only names files that exist. The workflow's concurrency group serializes
    # runs; --clobber makes a rerun with the same version safe.
    gh release view "$rolling" --repo "$repo" >/dev/null 2>&1 ||
        gh release create "$rolling" --repo "$repo" --latest=false \
            --title "MorfeOS sysupdate" --notes \
            "Rolling update source of systemd-sysupdate: the two newest MorfeOS versions. Not meant for manual download."
    # Never "Latest": releases/latest is the newest per-version release.
    gh release edit "$rolling" --repo "$repo" --latest=false

    assets=$(gh release view "$rolling" --repo "$repo" --json assets -q '.assets[].name')

    # The previous version is the newest other one in the published manifest.
    # A failed download must abort rather than look like "no previous version".
    old=
    if grep -qx SHA256SUMS <<<"$assets"; then
        old=$(gh release download "$rolling" --repo "$repo" --pattern SHA256SUMS --output -)
    fi
    previous=$(sed -n 's/^[0-9a-f]\{64\}  MorfeOS_\([^_]*\)_.*/\1/p' <<<"$old" |
        grep -vxF -- "$version" | sort -V | tail -n 1 || true)

    mkdir rolling
    cp SHA256SUMS rolling/SHA256SUMS
    if [[ -n $previous ]]; then
        # Only entries whose file is still there.
        while read -r sum name; do
            if grep -qxF -- "$name" <<<"$assets"; then
                printf '%s  %s\n' "$sum" "$name" >>rolling/SHA256SUMS
            fi
        done < <(grep -F -- "  MorfeOS_${previous}_" <<<"$old" || true)
    fi
    gpg --batch --yes --local-user "$key" --detach-sign --output rolling/SHA256SUMS.gpg rolling/SHA256SUMS

    gh release upload "$rolling" --repo "$repo" --clobber -- MorfeOS_*
    gh release upload "$rolling" --repo "$repo" --clobber -- rolling/SHA256SUMS rolling/SHA256SUMS.gpg

    # Asset names of versions that are neither the new nor the kept one.
    gh release view "$rolling" --repo "$repo" --json assets -q '.assets[].name' |
        while read -r name; do
            case $name in
            SHA256SUMS | SHA256SUMS.gpg | MorfeOS_"${version}"_* | MorfeOS_"${previous:-$version}"_*) ;;
            *) gh release delete-asset "$rolling" "$name" --repo "$repo" --yes ;;
            esac
        done
fi
