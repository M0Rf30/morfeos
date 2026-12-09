#!/bin/bash
# SPDX-License-Identifier: LGPL-2.1-or-later
#
# Install MorfeOS next to an existing LUKS-on-LVM Linux install on the same
# disk, from MorfeOS booted off a USB stick. The existing system keeps its
# ESP and boot loader; MorfeOS adds an XBOOTLDR partition for its UKIs, A/B
# /usr, swap, root and home in space freed by shrinking one ext4 logical
# volume. Nothing on the old volumes is deleted.
#
#   install-alongside.sh DISK LUKS_PARTNO VG LV NEW_LV_SIZE [--dry-run]
#   install-alongside.sh /dev/nvme0n1 2 MyVolGroup home 320G
set -euo pipefail

disk=$1 partno=$2 vg=$3 lv=$4 newsize=$5 dry=${6:-}
part=$(lsblk -lnpo NAME,PARTN "$disk" | awk -v n="$partno" '$2 == n { print $1 }')
run() { echo "+ $*" >&2; [[ $dry == --dry-run ]] || "$@"; }

[[ -b $part ]] || { echo "no partition $partno on $disk" >&2; exit 1; }
[[ $(lsblk -no FSTYPE "$part") == crypto_LUKS ]] || { echo "$part is not LUKS" >&2; exit 1; }
if findmnt -rno SOURCE | grep -q "^$disk"; then
    echo "$disk has mounted partitions; boot MorfeOS from the USB stick" >&2
    exit 1
fi

read -rsp "Passphrase for $part: " pass; echo >&2
cryptsetup open --key-file=<(printf %s "$pass") "$part" morfeos-old
trap 'vgchange -an "$vg" >/dev/null 2>&1 || :; cryptsetup close morfeos-old 2>/dev/null || :' EXIT
vgchange -ay "$vg"

# The LV being shrunk must end the PV, or the freed extents sit in the middle.
last=$(pvs --noheadings --segments -o seg_start_pe,lv_name --sort seg_start_pe /dev/mapper/morfeos-old | awk 'END { print $2 }')
[[ $last == "$lv" ]] || { echo "$vg/$lv is not the last LV on the PV ($last is)" >&2; exit 1; }

if (($(lvs --noheadings --units b --nosuffix -o lv_size "$vg/$lv") > $(numfmt --from=iec "$newsize"))); then
    run lvreduce --yes --resizefs -L "$newsize" "$vg/$lv"
fi
run vgchange -an "$vg"

# Shrink the PV to its allocated extents, then LUKS and the partition to match.
read -r pe_start pe_size alloc < <(pvs --noheadings --units b --nosuffix -o pe_start,vg_extent_size,pv_pe_alloc_count /dev/mapper/morfeos-old)
pv_bytes=$((pe_start + alloc * pe_size))
run pvresize --yes --setphysicalvolumesize "${pv_bytes}b" /dev/mapper/morfeos-old
luks_sectors=$((pv_bytes / 512))
run cryptsetup resize --key-file=<(printf %s "$pass") --size "$luks_sectors" morfeos-old
offset=$(cryptsetup luksDump "$part" | awk '/^\toffset:/ { print $2; exit }')
start=$(cat "/sys/class/block/${part##*/}/start")
end_sector=$((start + offset / 512 + luks_sectors - 1))
run vgchange -an "$vg"
run cryptsetup close morfeos-old
run sfdisk --no-reread -N "$partno" "$disk" <<<"$start,$((end_sector - start + 1))"
run partx -u "$disk"

# MorfeOS partitions from the image's own definitions, minus the ESP: the
# existing one stays, and MorfeOS UKIs go to a new XBOOTLDR, which
# systemd-boot reads and sysupdate (PathRelativeTo=boot) writes.
# Root, swap and home (the FactoryReset ones) are left to the first boot
# from the disk: their TPM2 keys are bound to PCR 7, which differs between
# this USB boot and a boot through the disk's own boot loader.
defs=$(mktemp -d)
cp /usr/lib/repart.d/*.conf "$defs"
rm "$defs/00-esp.conf" $(grep -l '^FactoryReset=yes' "$defs"/*.conf)
# Without root and home to share it, repart would hand all the free space to
# /usr; pin each partition at its minimum and leave the rest to the first boot.
sed -i -e '/^SizeMaxBytes=/d' -e '/^SizeMinBytes=/{p;s//SizeMaxBytes=/}' "$defs"/*.conf
cat >"$defs/01-xbootldr.conf" <<'EOF'
[Partition]
Type=xbootldr
Format=vfat
SizeMinBytes=1G
SizeMaxBytes=1G
CopyFiles=/boot/EFI/Linux:/EFI/Linux
EOF
run systemd-repart --dry-run=$([[ $dry == --dry-run ]] && echo yes || echo no) \
    --definitions="$defs" "$disk"
echo "Done. Reboot without the USB stick and pick MorfeOS in the systemd-boot menu." >&2
