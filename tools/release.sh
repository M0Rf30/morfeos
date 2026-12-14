#!/bin/bash
# SPDX-License-Identifier: LGPL-2.1-or-later
# Publish the image in mkosi.output as a GitHub release of M0Rf30/morfeos.
# systemd-sysupdate on installed systems reads SHA256SUMS(.gpg) and the files
# it lists from releases/download/sysupdate/ (mkosi.profiles/github-sysupdate):
# a rolling release that always holds the newest three versions, so releases
# published mid-download never 404 the files of an update in progress.
# The per-version releases stay for ChangeLog= and for older systems that still
# read releases/latest/download/.
#
# Staging also checks the update path before anything is published: the
# manifests must verify against the keyring shipped in the image, and every
# staged file must be matched by exactly one sysupdate transfer of the image.
#
# Usage: tools/release.sh              stage and publish
#        tools/release.sh --stage DIR  only stage the release files into DIR
# MORFEOS_GPG_KEY overrides the signing key. GITHUB_SHA (set by Actions;
# defaults to the local HEAD) is the commit the per-version tag points at.
set -euo pipefail

repo=M0Rf30/morfeos
rolling=sysupdate
# Versions kept in the rolling release. The workflow keeps more per-version
# releases than this, so the ChangeLog= link of every offered version resolves.
rolling_keep=3
root=$(realpath "$(dirname "$0")/..")
key=${MORFEOS_GPG_KEY:-00F81ADD3C72F2A5CD5C6E04698A9BA7320AF878}

if [[ ${1:-} == --stage ]]; then
    dist=$(realpath "${2:?--stage needs a directory}")
    mkdir -p "$dist"
    publish=0
fi

cd "$root/mkosi.output"

if [[ -z ${dist:-} ]]; then
    # On disk next to the image: the payload is ~4 GiB, more than a tmpfs /tmp
    # typically allows.
    dist=$(mktemp -d -p "$PWD" release.XXXXXX)
    trap 'rm -rf "$dist"' EXIT
    publish=1
fi

target=${GITHUB_SHA:-$(git -C "$root" rev-parse HEAD)}
efi=$(ls MorfeOS_*_x86-64.efi)
version=${efi#MorfeOS_}
version=${version%_x86-64.efi}

cp "$efi" packages.txt "$dist/"
# Only what sysupdate needs: the full disk image compresses to more than
# GitHub's 2 GiB per-asset limit. Install from a local build instead.
# The /usr partition is the largest asset (~1.4 GiB, limit 2 GiB): --ultra -22
# saves ~70 MB over -19 on it. Its 128 MiB window is the most libzstd decoders
# accept by default, systemd-sysupdate's included.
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

# What an installed system does with a manifest: verify it against the keyring
# of the image it runs.
verify_manifest() {
    local gnupghome
    gnupghome=$(mktemp -d)
    gpgv --homedir "$gnupghome" --keyring "$root/mkosi.extra/usr/lib/systemd/import-pubring.pgp" \
        "$1.gpg" "$1" 2>/dev/null ||
        {
            rm -rf "$gnupghome"
            echo "$1 does not verify against mkosi.extra/usr/lib/systemd/import-pubring.pgp" \
                "(is the signing key $key the one shipped in the image?)" >&2
            return 1
        }
    rm -rf "$gnupghome"
}

# The runner (Ubuntu 24.04) has no systemd-sysupdate to run the definitions
# against a local directory, so check the Source MatchPattern of every transfer
# of the image against the staged names: each must find this version's file
# exactly once, and no staged payload file may be left unmatched.
check_transfers() {
    local dir=$root/mkosi.profiles/github-sysupdate/mkosi.extra/usr/lib/sysupdate.d
    local t pattern re f n
    local -A claimed=()
    local -a transfers=("$dir"/*.transfer)
    [[ -e ${transfers[0]} ]] || { echo "no transfers in $dir" >&2; return 1; }
    for t in "${transfers[@]}"; do
        pattern=$(sed -n '/^\[Source\]/,/^\[/s/^MatchPattern=//p' "$t")
        if [[ -z $pattern || $pattern == *\\ || $pattern == *" "* ]]; then
            echo "$t: expected one single-line pattern in [Source], got: $pattern" >&2
            return 1
        fi
        # Escape regex metacharacters, then expand the specifiers used by the
        # transfers: @v version, @u partition UUID, %a architecture.
        re=$(sed -e 's/[][\.*^$+?(){}|]/\\&/g' -e 's/%a/x86-64/g' \
            -e 's/@v/([0-9A-Za-z.~^+-]+)/g' -e 's/@u/[0-9a-f-]{32,36}/g' <<<"$pattern")
        if [[ $re == *[@%]* ]]; then
            echo "$t: unsupported specifier in $pattern; extend check_transfers" >&2
            return 1
        fi
        n=0
        for f in MorfeOS_*; do
            if [[ $f =~ ^${re}$ ]]; then
                if [[ ${BASH_REMATCH[1]} != "$version" ]]; then
                    echo "$t: $f carries version ${BASH_REMATCH[1]}, expected $version" >&2
                    return 1
                fi
                n=$((n + 1))
                claimed[$f]=$((${claimed[$f]:-0} + 1))
            fi
        done
        if ((n != 1)); then
            echo "$t: pattern $pattern matches $n staged files, expected 1" >&2
            return 1
        fi
    done
    for f in MorfeOS_*; do
        if ((${claimed[$f]:-0} != 1)); then
            echo "$f is matched by ${claimed[$f]:-0} transfers, expected 1" >&2
            return 1
        fi
    done
}

verify_manifest SHA256SUMS
check_transfers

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
    # A draft until the rolling release serves it: a failed or cancelled run
    # never leaves a public per-version release with missing assets, and the
    # next scheduled run compares against the latest published one. A rerun of
    # the same version reuses the draft (or the published release) and
    # overwrites its assets.
    if ! gh release list --repo "$repo" --limit 1000 --json tagName -q '.[].tagName' |
        grep -xF -- "$version" >/dev/null; then
        gh release create "$version" --repo "$repo" --draft --target "$target" \
            --title "MorfeOS $version" --notes-file "$notes"
    fi
    gh release upload "$version" --repo "$repo" --clobber -- *
fi

if ((publish)); then
    # Rolling release: new assets first, then the combined manifest, then drop
    # what the manifest no longer lists, so every manifest a client can fetch
    # only names files that exist. The workflow's concurrency group serializes
    # runs; every step below overwrites, so a rerun with the same version is safe.
    gh release view "$rolling" --repo "$repo" >/dev/null 2>&1 ||
        gh release create "$rolling" --repo "$repo" --latest=false \
            --title "MorfeOS sysupdate" --notes \
            "Rolling update source of systemd-sysupdate: the three newest MorfeOS versions. Not meant for manual download."
    # Never "Latest": releases/latest is the newest per-version release.
    gh release edit "$rolling" --repo "$repo" --latest=false

    assets=$(gh release view "$rolling" --repo "$repo" --json assets -q '.assets[].name')

    # The versions kept next to the new one are the newest others in the
    # published manifest. A failed download must abort rather than look like
    # "no previous version".
    old=
    if grep -qx SHA256SUMS <<<"$assets"; then
        old=$(gh release download "$rolling" --repo "$repo" --pattern SHA256SUMS --output -)
    fi
    kept=$(sed -n 's/^[0-9a-f]\{64\}  MorfeOS_\([^_]*\)_.*/\1/p' <<<"$old" |
        grep -vxF -- "$version" | sort -uV | tail -n "$((rolling_keep - 1))" | tr '\n' ' ' || true)

    mkdir rolling
    cp SHA256SUMS rolling/SHA256SUMS
    for previous in $kept; do
        # Only entries whose file is still there.
        while read -r sum name; do
            if grep -qxF -- "$name" <<<"$assets"; then
                printf '%s  %s\n' "$sum" "$name" >>rolling/SHA256SUMS
            fi
        done < <(grep -F -- "  MorfeOS_${previous}_" <<<"$old" || true)
    done
    gpg --batch --yes --local-user "$key" --detach-sign --output rolling/SHA256SUMS.gpg rolling/SHA256SUMS
    verify_manifest rolling/SHA256SUMS

    gh release upload "$rolling" --repo "$repo" --clobber -- MorfeOS_*
    # --clobber replaces an asset by deleting it first. Signature before
    # manifest: a client that catches the pair half-swapped sees a manifest the
    # signature does not match and fails closed, then retries at its next run.
    gh release upload "$rolling" --repo "$repo" --clobber -- rolling/SHA256SUMS.gpg
    gh release upload "$rolling" --repo "$repo" --clobber -- rolling/SHA256SUMS

    # Asset names of versions that are neither the new nor a kept one.
    gh release view "$rolling" --repo "$repo" --json assets -q '.assets[].name' |
        while read -r name; do
            v=${name#MorfeOS_}
            v=${v%%_*}
            case $name in
            SHA256SUMS | SHA256SUMS.gpg) ;;
            MorfeOS_*) [[ " $version $kept" == *" $v "* ]] || gh release delete-asset "$rolling" "$name" --repo "$repo" --yes ;;
            *) gh release delete-asset "$rolling" "$name" --repo "$repo" --yes ;;
            esac
        done

    # The rolling release serves this version: make it public and "Latest".
    gh release edit "$version" --repo "$repo" --draft=false --latest
fi
