# Arch Linux CLI Live ISO

This project builds a custom Arch Linux live ISO.

Goals:

- A bootable BIOS/UEFI live ISO
- Automatic root login at boot
- zsh as the default shell
- Preinstalled: fastfetch, fzf, zellij, ripgrep, eza, bat, dust, tree, neovim
- Networking through releng's default `systemd-networkd + iwd`
- No graphical desktop and no display manager

---

## Contents

- [1. Project layout](#1-project-layout)
- [2. Dockerfile](#2-dockerfile)
- [3. profile: the ISO recipe](#3-profile-the-iso-recipe)
- [4. Manual build](#4-manual-build)
- [5. Verifying the boot](#5-verifying-the-boot)
- [6. Making changes and rebuilding](#6-making-changes-and-rebuilding)

---

## 1. Project layout

Before touching anything, take a look at the current project layout:

```text
ArchCrate/
├── docker/
│   └── Dockerfile          build environment: archiso only
├── profile/
│   ├── packages.x86_64     package list
│   └── airootfs/
│       └── etc/skel/
│           ├── .zshrc
│           ├── .bashrc
│           ├── .ignore
│           └── .config/
│               ├── nvim/
│               └── nvimini/
└── README.md
```


Nothing is placed in `/root` for the live user. Build-time scripts under
`profile/airootfs/root/` run inside the chroot and are removed before the ISO
is packed. Boot configuration, getty autologin, and network services come from
the releng defaults.

---

## 2. Dockerfile

The build environment is defined by `docker/Dockerfile`, which has just two
lines:

```dockerfile
FROM archlinux:base-devel
RUN pacman -Syu --noconfirm archiso
```

- `FROM`: the official Arch base image.
- `RUN`: install `archiso` and its dependencies.

`archiso` installs:

```text
mkarchiso
pacstrap
arch-chroot
xorriso
mtools
dosfstools
squashfs-tools
e2fsprogs
libarchive
```

`mkarchiso` is the command that actually produces the ISO.

Two things matter when the container runs (full commands in 4.1 and 4.2):

- `--privileged`: `mkarchiso` needs mount/chroot, which a normal container
  does not allow.
- `-v "$PWD":/ArchCrate`: bind-mount the repository so build artifacts appear
  on the host.

---

## 3. profile: the ISO recipe

`profile/` is mkarchiso's input: it decides which packages are installed, which
files are shipped, and how the ISO boots.

This project does not ship a `profiledef.sh`. The build first copies the releng
profile and then overlays this repository's `profile/`, so `profiledef.sh`,
`efiboot/`, `syslinux/`, and `pacman.conf` all keep their releng defaults. The
ISO name, label, and compression are defaults too. Only two things are
customized:

- `profile/packages.x86_64`
- `profile/airootfs/etc/skel/`

### 3.1 packages.x86_64

This file is now the **releng default package list plus project additions**,
not a minimal list:

```text
releng defaults: 128 packages
[added]:          37 packages
total:           165 packages
```

The packages marked `[added]` at the end of the file:

```text
fastfetch
btop
fzf
zellij
ripgrep
ugrep
eza
bat
dust
tree
neovim
yazi
cmake
make
sccache
bazel
gcc
clang
lldb
cgdb
luarocks
ipython
python-pip
rust
nodejs
npm
bear
cppcheck
ty
ruff
bandit
pyright
lua-language-server
stylua
git
lazygit
onefetch
```

- `zsh`, `iwd`, and others are already present, so they are not added again.
- `ipython` provides the `ipython3` command, and `python-pip` provides `pip3`.
- `rust` provides `cargo`; `gcc` provides `g++`; `clang` provides `clangd` and
  `clang-format`.
- `ty`, `ruff`, `bandit`, and `cppcheck` are used by the main Neovim config;
  `pyright` remains installed for the native LSP config in `nvimini`.
- `nodejs` and `npm` are used by
  `profile/airootfs/root/customize_airootfs.sh` to install `cspell` and
  `@deepseek-ai/dsh` during the build.
- `yay` is AUR-only: pacstrap cannot install it from `packages.x86_64`, so it
  needs a separate AUR build step.
- `mason` is the Neovim plugin `mason.nvim` (AUR), not a system package; it
  belongs under `lua/plugins/` with lazy.nvim.
- `git` is there for zinit / lazy.nvim / mini.nvim to fetch plugins on first
  start.
- All default packages are kept, including `sudo`, `openssh`, `archinstall`,
  and the rescue tools.

releng's `profiledef.sh` enables both `bios.syslinux` and `uefi.systemd-boot`,
so the package list must keep `syslinux`.

### 3.2 Networking

- Wired: releng's `systemd-networkd` handles DHCP automatically.
- Wi-Fi: releng's `iwd`, driven by `iwctl`.
- No graphical network tools; everything happens on the command line.

---

## 4. Manual build

Here is the complete flow from a clean tree. Steps 4.1 and 4.2 run on the
**host**; 4.6 leaves the container and continues on the host; everything else
runs **inside the container**.

### 4.1 Build the Docker image (host)

```bash
cd /home/shiyue/Repository/ArchCrate

docker build -t archiso-builder docker
```

The image only needs to be built once. When you rebuild the ISO after changing
the profile, start at 4.2.

### 4.2 Start the build container (host)

```bash
docker run --rm -it --privileged --security-opt label=disable \
  -v "$PWD":/ArchCrate \
  -w /ArchCrate \
  archiso-builder \
  bash
```

`--privileged` is required for mkarchiso's mount/chroot work; it is not part of
the Dockerfile.

### 4.3 Copy the releng template (container)

```bash
rm -rf /ArchCrate/build /ArchCrate/out
mkdir -p /ArchCrate/build /ArchCrate/out
cp -a /usr/share/archiso/configs/releng /ArchCrate/build/profile
```

`/ArchCrate` is the repository as mounted in the container, while
`/ArchCrate/build` is mkarchiso's working directory (`-w`). On the host these
are `build/` and `out/` in the repository root. Neither directory exists in a
fresh checkout; the `mkdir` below creates them on the host through the bind
mount. The build directory holds the installed root filesystem
(`x86_64/airootfs`), the ISO staging tree (`iso/`), and pacman/build state; it
can grow to several GiB and is disposable. `out/` holds only the finished ISO
and `SHA256SUMS`.

mkarchiso does not clean an existing working directory by itself, so the
`rm -rf` above guarantees a clean build.

`mkarchiso` reads exactly the profile directory you pass; it does not merge
profiles on its own. This project's `profile/` is only an overlay
(`packages.x86_64` plus `airootfs/etc/skel/`), so the releng copy supplies
`profiledef.sh`, the boot loaders, `pacman.conf`, and every other file that is
not overridden. Without it, mkarchiso stops with `Profile '...' is missing
'profiledef.sh'!`.

### 4.4 Overlay this project's profile

```bash
cp -a /ArchCrate/profile/. /ArchCrate/build/profile/
```

`cp -a` merges directory contents, so only files with the same path are
replaced; everything else keeps its releng default. `packages.x86_64` is a
complete list, so it replaces the releng package list rather than appending to
it.

After the overlay:

```text
/ArchCrate/build/profile/packages.x86_64          from this project
/ArchCrate/build/profile/airootfs/etc/skel/      this project's skel config
profiledef.sh, efiboot, syslinux, ...            from releng
```

`profile/airootfs` is a standard directory, so this configuration enters the
ISO with the overlay; no separate file copies are needed.

### 4.5 Build the ISO

```bash
mkarchiso -v \
  -w /ArchCrate/build \
  -o /ArchCrate/out \
  /ArchCrate/build/profile
```

Expect 10 to 30 minutes.

### 4.6 Leave the container and restore ownership (host)

The container runs as root, so the files it creates in the bind-mounted
`build/` and `out/` belong to root on the host. Nothing is broken; this step
simply hands those directories back to your user so you can inspect, copy, or
delete them without sudo.

```bash
exit
sudo chown -R "$USER:$USER" build out
ls -lh out
sha256sum out/*.iso
```

---

## 5. Verifying the boot

### 5.1 System and tools

```bash
cat /etc/os-release
echo "$SHELL"          # /usr/bin/zsh
fastfetch
btop --version
fzf --version
zellij --version
rg --version
ugrep --version
eza --version
bat --version
dust --version
tree --version
yazi --version
lazygit --version
cmake --version
make --version
sccache --version
bazel --version
g++ --version
clang --version
clangd --version
clang-format --version
bear --version
cppcheck --version
lldb --version
cgdb --version
luarocks --version
ty --version
ruff --version
bandit --version
pyright --version
lua-language-server --version
stylua --version
node --version
npm --version
cspell --version
dsh --version
ipython3 --version
pip3 --version
cargo --version
git --version
onefetch --version
nvim --version
NVIM_APPNAME=nvimini nvim --version
```

### 5.2 Networking

```bash
ip a
iwctl
```

Inside `iwctl`:

```text
device list
station wlan0 scan
station wlan0 get-networks
station wlan0 connect <SSID>
exit
```

Wired networking is handled automatically by `systemd-networkd`.

---

## 6. Making changes and rebuilding

### 6.1 Add a file

Create:

```text
profile/airootfs/etc/example.conf
```

It becomes this path in the ISO:

```text
/etc/example.conf
```

Rebuild and you are done.

### 6.2 Always rebuild

The ISO is read-only; changes made at runtime are never written back to the
source tree. Run `mkarchiso` again after every change.
