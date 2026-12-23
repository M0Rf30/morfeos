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
  (portal dialogs, notifications, screen capture), tern. skwir is also the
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
  jj`), so they stay out of `/usr`. The fish `ls`, `cat`, `top` and `htop`
  use eza, bat and btop when installed: `mise use -g bat btop dust eza sd xh
  aqua:dalance/procs`
- Flathub, FlatPark, m0rf30 and ArtCraft flatpak remotes, added to each user's
  installation only (`mkosi.profiles/flatpak`, which also removes the flatpak
  package's own system Flathub remote), so `flatpak install` never lands on
  the root partition. The system installation has no remotes
- oh-my-pi through mise: `mise use -g oh-my-pi`
- nftables host firewall (see [Network](#network)); open ports for local
  services in `/etc/nftables.d/*.nft`, e.g.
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

aulos, mandara, skwir, tern and rayfish come from the
[home:M0Rf30](https://build.opensuse.org/project/show/home:M0Rf30) OBS repository,
built from [M0Rf30/PKGBUILD](https://github.com/M0Rf30/PKGBUILD).

## Releases and updates

Releases are built by the `release` GitHub Actions workflow, which runs on:

- every push to `main`, except pushes that only touch `*.md`, `TODO`,
  `LICENSE`, `.gitignore` or `.editorconfig`;
- a daily schedule (03:00 UTC), which publishes only when something changed:
  it compares `packages.txt` (package versions, a digest of the package files
  and the source commit) with the latest published release and skips when they
  are identical;
- `gh workflow run release.yml`. Only the `main` branch builds and publishes;
  a dispatch from another branch does nothing.

**Every commit to `main` that touches the image therefore ships to installed
systems** at their next update, with no review step. The one gate is the boot
test: the workflow boots the freshly built image in a VM and fails when any
unit failed, and nothing is published after a failed build or boot. CI builds
against the newest Arch Linux Archive snapshot (`mkosi latest-snapshot`), so
the daily run also picks up Arch updates; the `Snapshot=` line in
`mkosi.conf.d/arch/mkosi.conf` only makes local builds reproducible.

It publishes the UKI and the split `/usr`, verity and verity signature
partitions, plus a `SHA256SUMS` signed with the MorfeOS release key.
Installed systems fetch them with `systemd-sysupdate` from the rolling
`sysupdate` release, `releases/download/sysupdate/`
(`mkosi.profiles/github-sysupdate`), and verify the signature against
`/usr/lib/systemd/import-pubring.pgp`. Before publishing, `tools/release.sh`
checks that the staged `SHA256SUMS` and `SHA256SUMS.gpg` verify against that
keyring, and that every staged file is matched by exactly one of the image's
sysupdate transfers, so a key or naming mismatch fails the run instead of
silently stopping updates on every machine.

The rolling release is kept by `tools/release.sh` and always holds the files of
the three newest versions, with one combined signed `SHA256SUMS`. A release
published while a system is downloading therefore never breaks that download,
which a moving `releases/latest` did (404 on the remaining files). A new
version is first created as a draft per-version release, then added to the
rolling release, and only then made public ("Latest"): a failed run leaves no
half-uploaded public release and is retried by the next scheduled run.
Per-version releases (`releases/latest/download/` for systems that predate
the rolling release; each update's changelog link points at the `main`
commit log, so pruning never breaks it) are
pruned to the newest seven. The `sysupdate` release is never "Latest" and is
never pruned.

A bad update is rolled back by boot counting: systemd-boot tries a newly
installed UKI a limited number of times (`TriesLeft=` in
`90-morfeos-kernel.transfer`) and falls back to the previous version, which
stays installed, when it never gets blessed. A boot is blessed
(`systemd-bless-boot`) only when `boot-complete.target` is reached, which waits
for multi-user and graphical targets, the firewall, resolver and
NetworkManager, the login screen's greeter, and
`systemd-boot-check-no-failures.service`: any failed unit refuses the boot.
(Boot counting needs systemd-boot to run the UKI; a boot from the USB stick or
a VM is not counted.)

The automatic update timer skips a run while `systemd-sysupdated` is acquiring,
installing or vacuuming (for example a GUI or `updatectl` update), because the
`systemd-sysupdate` command has no lock of its own. The next timer run retries.

`tools/release.sh --stage <dir>` produces and checks the same files locally
without publishing.

The full disk image is larger than GitHub's 2 GiB asset limit, so it is not
part of releases: install from a local build.

## Signing keys

Images are signed for Secure Boot with your own key (`mkosi genkey`). The key
is required to sign updates, so store it safely.

The release workflow signs with the same key: it holds `MKOSI_KEY`,
`MKOSI_CRT` and `RELEASE_GPG_KEY` as secrets of the `release` GitHub
environment, which only the `main` branch may deploy to, and writes the mkosi
key to the runner for the build (removed again before publishing). The release
GPG key is imported only by the publish step, after the build. Whoever can
push to `main` can still read them, so protect that branch; to rotate a secret,
`gh secret set <NAME> --env release < file`.

Replacing the Secure Boot key breaks every installed machine until it is moved
over by hand, because the firmware, the TPM and the bootloader all trust the
old one:

1. On each machine, while it still runs an old-key image: add a recovery key
   and a TPM2 slot for the new key to every LUKS volume it unlocks with the TPM
   (root, swap, and any volume in `/etc/crypttab`). Pass `--tpm2-pcrlock=` so
   the slot isn't tied to a stale `/var/lib/systemd/pcrlock.json`:
   `systemd-cryptenroll --recovery-key <dev>` and `systemd-cryptenroll
   --tpm2-device=auto --tpm2-pcrs= --tpm2-pcrlock= --tpm2-public-key=<new
   tpm2-pcr-public-key.pem> --tpm2-public-key-pcrs=11 <dev>`.
2. Publish a release signed with the new key and boot it with Secure Boot in
   Setup Mode. Then replace the bootloader on the ESP, which sysupdate never
   updates (it only installs UKIs): copy
   `/usr/lib/systemd/boot/efi/systemd-bootx64.efi.signed` over
   `/efi/EFI/systemd/systemd-bootx64.efi` and `/efi/EFI/BOOT/BOOTX64.EFI`.
   Otherwise the firmware refuses the old-key bootloader once the new key is
   enrolled ("Operating System Loader has no signature").
3. Enroll the new key in the firmware (PK, KEK and db). Dell firmware refuses
   PK while in Audit Mode, so leave Audit Mode in the firmware setup first. The
   certificate the firmware accepted had `basicConstraints=CA:FALSE` and no
   other extensions.

Updates are signed with the MorfeOS release key, an ed25519 key with
fingerprint `00F81ADD3C72F2A5CD5C6E04698A9BA7320AF878` (the default of
`tools/release.sh`). Installed systems trust exactly the keys in
`mkosi.extra/usr/lib/systemd/import-pubring.pgp`, so replacing the key needs
two releases:

1. Generate the new key. Add its public key to the keyring (`gpg --export
   <old> <new> > mkosi.extra/usr/lib/systemd/import-pubring.pgp`) and publish a
   release signed with the *old* key (`MORFEOS_GPG_KEY=<old fingerprint>`, with
   the old key still in `RELEASE_GPG_KEY`).
2. Once the machines have installed it, put the new private key into
   `RELEASE_GPG_KEY`, change the default `key` in `tools/release.sh` and
   publish. Drop the old key from the keyring in a later release.

A machine that skips step 1 and updates after step 2 cannot verify releases
any more and must be reinstalled or updated from a local build.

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

The same key signs fwupd's EFI binary, which UEFI firmware (BIOS) updates need
with Secure Boot on. That step only works with a key file: images built with a
smartcard key can't install UEFI firmware updates.

## Installation

Before installing, put Secure Boot in *setup mode* in the firmware
(`systemctl reboot --firmware-setup` from an existing Linux system) and protect
the firmware setup with a password.

Write the image to a USB drive with `mkosi burn /dev/<usb>` and boot it. The
"Installer" UKI profile runs `systemd-sysinstall`, which asks for the target
drive, partitions it, copies MorfeOS and installs the boot loader. Reboot into
the target drive afterwards.

To install next to an existing LUKS-on-LVM Linux on the same disk, run
`morfeos-install-alongside` from the USB boot (see the script's header). It
asks before it shrinks anything (`--yes` skips the question, `--dry-run` only
prints the commands) and keeps the existing ESP, putting MorfeOS's kernels on a
1 GiB XBOOTLDR partition. The "Live System" profile gives a root shell where
you can run `systemd-sysinstall` yourself (see systemd-sysinstall(8)).

A new ESP is sized at 1 GiB (about 750 MiB on the smallest 18 GiB disk): one UKI
is about 110 MiB and updates keep two. An ESP left by another OS is reused
whatever its size (the 100 MiB minimum in `repart.d/00-esp.conf` is only a
floor, because a higher one would stop first-boot partitioning there), so
keep an XBOOTLDR partition next to a small one.

## Boot menu

The boot menu is hidden: the default (newest) entry boots at once. Hold a key
(for instance Space) as the firmware hands over to systemd-boot to see the
menu, which also lists the profiles of the UKI: Installer, Live System, Storage
Target Mode, Emergency, Debug and two factory resets.

Every profile is part of the one UKI that updates deliver, so they exist on
installed machines too. None of them reaches your data:

- The root and swap partitions' TPM2 keys need a PCR 11 value signed with the
  image key. systemd-repart sets that up at first boot by itself, because
  systemd-stub hands it the UKI's public key; only the default, Emergency,
  Debug profiles are signed (`SignExpectedPcr=` in `mkosi.uki-profiles/`).
  Live System, Installer and Storage Target Mode measure different values and
  have no signature, so they can't unlock root. The home partition itself is
  not encrypted, so systemd-homed creates home areas as LUKS images locked
  with the user's password (`homectl --storage=luks`, its default here); a
  home area created with `--storage=directory` or `subvolume` is readable
  from those profiles.
- Live System gives a root shell (autologin, no password) on a RAM root, and
  Storage Target Mode exports the disks, encrypted as they are, over NVMe-TCP.
  Neither gets further than someone who takes the disk out, but both are for
  someone at the keyboard: protect the firmware setup with a password.
- **Factory resets ask first.** Both factory-reset profiles boot only the
  initrd and ask you to type `RESET`; anything else restarts. Confirmed, they
  record a factory reset request (and, for "+ TPM2 Clear", a firmware TPM clear
  request) and reboot; the next boot erases root, swap and home and sets the
  machine up anew. "+ TPM2 Clear" is the one to use when the TPM no longer
  unlocks the disk.

## Network

NetworkManager (with iwd for Wi-Fi) manages the interfaces; it does not hand
DHCP-provided DNS servers to the system.

**DNS is strict DNS-over-TLS.** `/usr/lib/systemd/resolved.conf.d/50-morfeos.conf`
sets Cloudflare's malware-blocking resolvers (1.1.1.2, 1.0.0.2 and their IPv6
twins) with `DNSOverTLS=yes` and no fallback, a deliberate choice: queries are
never sent in the clear and a network cannot downgrade them. The cost is that
DNS fails completely on networks that block TCP port 853 and on captive portals
that answer DNS themselves until you log in. To log in to a portal, relax it
for a while, with a drop-in in `/etc` (writable, and not touched by updates):

```sh
run0 mkdir -p /etc/systemd/resolved.conf.d
printf '[Resolve]\nDNSOverTLS=opportunistic\nFallbackDNS=1.1.1.1 9.9.9.9\n' |
    run0 tee /etc/systemd/resolved.conf.d/99-portal.conf
run0 systemctl restart systemd-resolved
```

Remove the file and restart `systemd-resolved` once you are online. The same
setting is how you would pick other resolvers permanently.

Time comes from ntpd-rs with NTS-authenticated sources only. NTS and DoT both
check TLS certificates, so a clock that is years off (for example a dead RTC
battery) cannot fix itself over the network: set it by hand once, with
`run0 timedatectl set-time '2026-12-14 12:00'`, and ntpd-rs takes
over (it may jump forward by any amount at startup).

**Firewall.** `/etc/nftables.conf` drops all incoming traffic except loopback,
replies to outgoing connections, ICMP, DHCP replies, the rayfish interface and
port, LAN UPnP replies, and only DNS (53) and DHCP (67) from rootful podman
bridges. Forwarding is allowed for podman networks and shared connections
only. Open further ports in
`/etc/nftables.d/*.nft` and run `systemctl reload nftables`. NetworkManager
connection sharing (Wi-Fi hotspot, "Shared to other computers") works: while a
shared connection is up, a dispatcher script puts its interface in the
`nm_shared_ifaces` set, which accepts DHCP and DNS from its clients and
forwards their traffic. Reloading nftables empties the set, so reconnect a
shared connection after a reload.

**SSH is off.** `sshd.service` is disabled (Arch's openssh has no `sshd.socket`)
and port 22 is closed. To accept SSH logins, enable the daemon and open the
port:

```sh
run0 systemctl enable --now sshd.service
echo 'add element inet filter local_tcp_ports { 22 }' |
    run0 tee /etc/nftables.d/ssh.nft
run0 systemctl reload nftables
```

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
