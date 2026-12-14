# Host: MorfeOS (immutable Arch)
This machine runs MorfeOS (`/etc/os-release`: `ID_LIKE=morfeos-arch`), an image-based Arch built with mkosi. The image's source of truth is https://github.com/M0Rf30/morfeos (README.md, mkosi.conf, mkosi.profiles/). Read it before guessing how the system works.

## Immutable system
- `/usr` is a read-only, signed erofs image (dm-verity, A/B). Updates come from `systemd-sysupdate`. There is no `pacman -S` or `make install` on the host, and nothing can be written under `/usr`.
- Most of `/etc` is symlinks into `/usr/share/factory/etc`, so it is read-only too. These are writable: `/etc/nftables.d/*.nft` (open ports, e.g. `add element inet filter local_tcp_ports { N }`), `/etc/containers/{networks,systemd,containers.conf.d,registries.conf.d,certs.d}`, `/etc/subuid`, `/etc/subgid`, `/etc/hostname`, `/etc/greetd`, `/etc/mandara`.
- A system-level change goes into the image repo (package list, `mkosi.extra/`, tmpfiles, presets) and needs a rebuild. Never hand-patch the host for it.
- There is no `sudo`. Use `run0` for privileged commands.
- `/tmp` is an 8G tmpfs with a user quota. Put large builds and caches under `~/.cache` or the project directory.
- coreutils are uutils (Rust). The GNU binaries are in `/usr/lib/morfeos/gnu/` for comparing behaviour. Other image tools include rg, fd, bat, eza, sd, dust, procs, xh, zoxide, fzf, podman, distrobox, mise, python3 (no pip), and wl-clipboard.

## Where tools come from (in this order)
1. **mise**: all per-user CLI tools and language runtimes. They install into the home folder and never touch `/usr`.
   - Global tools: `mise use -g <tool>[@ver]`, written to `~/.config/mise/config.toml`. Per-project: `mise use <tool>`, written to `mise.toml`. One-off: `mise x <tool> -- <cmd>`.
   - Backends: the registry, `github:owner/repo`, `aqua:`, `conda:` (git and pkg-config come from here), `cargo:`, `npm:`, `pipx:`, `go:`.
   - Check what's installed with `mise ls` or `mise which <bin>`. A missing CLI is added with mise, not with curl|sh, `pip install --user`, `npm -g`, or copies into `~/.local/bin`.
   - `mise activate` only runs in interactive fish. Non-interactive scripts and services use `mise x --` or `~/.local/share/mise/shims`.
2. **distrobox `dev`** (Arch container, `podman`): use it for anything that needs a C toolchain or system packages, such as gcc, make, cmake, makepkg, `-dev` libraries, and pacman.
   - Check `distrobox list` first. If there is no `dev` box, create it with `distrobox create -n dev -i quay.io/toolbx/arch-toolbox:latest`.
   - The host has no gcc, cc, make, cmake, or node. Run builds as `distrobox enter dev -- <cmd>`. `$HOME` is shared, so paths are the same, and mise tools are on PATH inside the container too.
   - Install packages inside the container with `distrobox enter dev -- sudo pacman -S --needed <pkg>`. Make a separate box only when a project needs an isolated environment.
3. **flatpak --user**: GUI apps. Remotes (flathub, flatpark, m0rf30, artcraft) are set up in the user installation only (the system installation has none), so installs go into the home, never the root partition. Use `--user`.
4. **podman** (rootless; there is no docker): services and throwaway environments. Quadlets go in `~/.config/containers/systemd/`.

## Desktop and session
- Wayland only: the niri compositor with the Mandara shell. There is no X server and no Xwayland, so X11-only tools (xdotool, xclip, xrandr) will not work. Use wl-clipboard and niri msg.
- The terminal is kitty and the user shell is fish (the agent's bash tool is still bash). Secrets go through oo7 (Secret Service). `SSH_AUTH_SOCK` is `$XDG_RUNTIME_DIR/ssh-agent.socket`.
- The home directory is managed by systemd-homed. Time sync is ntpd-rs with NTS. Networking is NetworkManager with iwd plus systemd-resolved. The firewall is nftables. The kernel is linux-cachyos.
