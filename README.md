# ⸭ MorfeOS

MorfeOS is an immutable Arch Linux based distribution, forked from
[ParticleOS](https://github.com/systemd/particleos). It is built with
[mkosi](https://github.com/systemd/mkosi) and uses an A/B signed dm-verity
`/usr`, unified kernel images, TPM2-bound LUKS for the root partition,
systemd-homed users and systemd-sysupdate for updates.

What it ships:

- Kernel: `linux-cachyos` from chaotic-aur. The `multikernel` branch builds
  with `linux-multikernel` ([Multikernel Linux](https://multikernel.io)) and
  `kerf` instead
- Desktop: [Mandara](https://github.com/M0Rf30) shell on niri, with the Mandara
  greeter on greetd
- Rust-first apps, no GTK/Qt toolkit stack: skwir, oo7 (Secret Service),
  [xdg-desktop-portal-gpui](https://github.com/M0Rf30/xdg-desktop-portal-gpui)
  (portal dialogs, notifications, screen capture), kitty. skwir is also the
  portal file chooser
- kmscon on the text consoles
- fish with the Tide prompt as the default user shell
- Rust userland: uutils answers to every coreutils command (the GNU binaries
  are kept out of `PATH` in `/usr/lib/morfeos/gnu`), zlib-ng in place of zlib
- Wayland only: no X server, not even Xwayland
- Zed (Flathub), Helium (FlatPark), Aulos and Quill (m0rf30
  remote), installed on
  each user's first login by `flatpak preinstall --user`, into the home rather
  than the root partition
- ntpd-rs for time, using only NTS-authenticated sources
- podman and distrobox for mutable environments (`distrobox create -n dev -i
  quay.io/toolbx/arch-toolbox:latest` gives an Arch container for git, yay,
  makepkg and build dependencies; the toolbx image already ships the packages
  distrobox-init would otherwise install on first enter); rootless podman gets
  subordinate IDs for every systemd-homed UID and UIDs 1000-1099 (`/etc/subuid`)
- mise for per-user command-line tools in the home folder (`mise use -g gh sops
  jj`), so they stay out of `/usr`
- Flathub, FlatPark, m0rf30 and ArtCraft flatpak remotes, added to each user's
  installation only (`mkosi.profiles/flatpak`), so `flatpak install` never
  lands on the root partition. The system installation has no remotes
- oh-my-pi through mise: `mise use -g oh-my-pi`
- nftables host firewall; open ports for local services in
  `/etc/nftables.d/*.nft`, e.g.
  `add element inet filter local_tcp_ports { 4662 }`

Only `linux-cachyos` and `networkmanager-iwd` (with `libnm-iwd`) may come from
chaotic-aur: the
build fails if any other chaotic package ends up in the image.

## Building

```sh
mkosi genkey                 # once: Secure Boot / verity key, keep it safe
mkosi -f build
mkosi vm                     # boot it in a VM
```

Images are versioned by UTC build time (`YYYYMMDD.HHMM`, see `mkosi.version`).
To boot an existing build again, pin its version:
`mkosi --image-version=<version> vm`.

aulos, mandara, skwir and rayfish come from the
[home:M0Rf30](https://build.opensuse.org/project/show/home:M0Rf30) OBS repository,
built from [M0Rf30/PKGBUILD](https://github.com/M0Rf30/PKGBUILD).

## Releases and updates

Releases are built by the `release` GitHub Actions workflow
(`gh workflow run release.yml`). It publishes the UKI and the split `/usr`,
verity and verity signature partitions, plus a `SHA256SUMS` signed with the
MorfeOS release key. Installed systems fetch them with `systemd-sysupdate`
from the rolling `sysupdate` release, `releases/download/sysupdate/`
(`mkosi.profiles/github-sysupdate`), and verify the signature against
`/usr/lib/systemd/import-pubring.pgp`.

The rolling release is kept by `tools/release.sh` and always holds the files of
the current and the previous version, with one combined signed `SHA256SUMS`.
A release published while a system is downloading therefore never breaks that
download, which a moving `releases/latest` did (404 on the remaining files).
Per-version releases are published too (the changelog link of each update, and
`releases/latest/download/` for systems that predate the rolling release); the
workflow keeps the newest seven. The `sysupdate` release is never "Latest" and is
never pruned.

The automatic update timer skips a run while `systemd-sysupdated` is acquiring,
installing or vacuuming (for example a GUI or `updatectl` update), because the
`systemd-sysupdate` command has no lock of its own. The next timer run retries.

The workflow needs the repository secrets `MKOSI_KEY`, `MKOSI_CRT` (the same
key as local builds) and `RELEASE_GPG_KEY`. `tools/release.sh --stage <dir>`
produces the same files locally without publishing.

The full disk image is larger than GitHub's 2 GiB asset limit, so it is not
part of releases: install from a local build.

## Signing keys

Images are signed for Secure Boot with your own key (`mkosi genkey`). The key
is required to sign updates, so store it safely.

The key can live on a smartcard. Set it in `mkosi.local.conf`:

```
[Validation]
SecureBootKey=pkcs11:object=Private key 1;type=private
SecureBootKeySource=provider:pkcs11
SignExpectedPcrKey=pkcs11:object=Private key 1;type=private
SignExpectedPcrKeySource=provider:pkcs11
VerityKey=pkcs11:object=Private key 1;type=private
VerityKeySource=provider:pkcs11
```

## Installation

Before installing, put Secure Boot in *setup mode* in the firmware
(`systemctl reboot --firmware-setup` from an existing Linux system) and protect
the firmware setup with a password.

Write the image to a USB drive with `mkosi burn /dev/<usb>` and boot it. The
"Installer" UKI profile runs `systemd-sysinstall`, which asks for the target
drive, partitions it, copies MorfeOS and installs the boot loader. Reboot into
the target drive afterwards.

To install next to an existing LUKS-on-LVM Linux on the same disk, run
`morfeos-install-alongside` from the USB boot (see the script's header). The "Live System" profile gives a root shell where
you can run `systemd-sysinstall` yourself (see systemd-sysinstall(8)).

## LUKS recovery key

To add a recovery password to the TPM2-enrolled root partition:
`cryptsetup luksAddKey --token-type systemd-tpm2 /dev/<id>`

## Firmware

Only firmware that a kernel module declares as a dependency is included. Add
`FirmwareInclude=` in `mkosi.local.conf` for anything missing.

## systemd-homed

After the first login, run:

```sh
homectl update --auto-resize-mode=off --disk-size=max --luks-discard=on
```

This avoids slow boot and shutdown, and keeps the home directory accessible
when it can't be resized.

## Virtual machines

With `mkosi vm`, the root password is `morfeos` and a user `morfeos` with
password `morfeos` is created.
