# ArchCrateOS

This project builds a custom Arch Linux live ISO.

Goals:

- A bootable BIOS/UEFI live ISO
- Automatic root login at boot
- zsh as the default shell
- CLI tools and development toolchains listed in `profile/packages.x86_64`
- Networking through releng's default `systemd-networkd + iwd`
- No graphical desktop and no display manager

---

## Contents

- [1. Project layout](#1-project-layout)
- [2. Dockerfile](#2-dockerfile)
- [3. Manual build](#3-manual-build)

---

## 1. Project layout

Before touching anything, take a look at the current project layout:

```text
ArchCrateOS/
├── docker/
│   └── Dockerfile          build environment: archiso only
├── profile/
│   ├── packages.x86_64     package list
│   └── airootfs/
│       ├── etc/skel/
│       │   ├── .zshrc
│       │   ├── .bashrc
│       │   ├── .ignore
│       │   └── .config/
│       │       ├── nvim/
│       │       └── nvimini/
│       └── root/
│           └── customize_airootfs.sh   build-time npm hook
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

Two things matter when the container runs (full commands in 3.1 and 3.2):

- `--privileged`: `mkarchiso` needs mount/chroot, which a normal container
  does not allow.
- `-v "$PWD":/ArchCrateOS`: bind-mount the repository so build artifacts appear
  on the host.

---

## 3. Manual build

Here is the complete flow from a clean tree. Steps 3.1 and 3.2 run on the
**host**; 3.5 leaves the container and continues on the host; everything else
runs **inside the container**.

### 3.1 Build the Docker image (host)

```bash
cd /home/shiyue/Repository/ArchCrateOS

docker build -t archiso-builder docker
```

The image only needs to be built once. When you rebuild the ISO after changing
the profile, start at 3.2.

### 3.2 Start the build container (host)

```bash
docker run --rm -it --privileged --security-opt label=disable \
  -v "$PWD":/ArchCrateOS \
  -w /ArchCrateOS \
  archiso-builder \
  bash
```

`--privileged` is required for mkarchiso's mount/chroot work; it is not part of
the Dockerfile.

### 3.3 Prepare the profile (container)

```bash
rm -rf /ArchCrateOS/build /ArchCrateOS/out
mkdir -p /ArchCrateOS/build /ArchCrateOS/out
cp -a /usr/share/archiso/configs/releng /ArchCrateOS/build/profile
cp -a /ArchCrateOS/profile/. /ArchCrateOS/build/profile/
```

`/ArchCrateOS` is the repository as mounted in the container, while
`/ArchCrateOS/build` is mkarchiso's working directory (`-w`). On the host these
are `build/` and `out/` in the repository root. Neither directory exists in a
fresh checkout; the `mkdir` above creates them on the host through the bind
mount. The build directory holds the installed root filesystem
(`x86_64/airootfs`), the ISO staging tree (`iso/`), and pacman/build state; it
can grow to several GiB and is disposable. `out/` holds only the finished ISO
and `SHA256SUMS`.

mkarchiso does not clean an existing working directory by itself, so the
`rm -rf` above guarantees a clean build.

`mkarchiso` reads exactly the profile directory you pass and does not merge
profiles on its own. The first copy provides the releng base
(`profiledef.sh`, boot loaders, `pacman.conf`, and other defaults); the second
copy overlays this project's `packages.x86_64` and `airootfs/`. `cp -a` merges
directories, so only files with the same path are replaced; everything else
keeps its releng default. `packages.x86_64` is a complete list, so it replaces
the releng package list rather than appending to it.

After the overlay:

```text
/ArchCrateOS/build/profile/packages.x86_64          from this project
/ArchCrateOS/build/profile/airootfs/etc/skel/      this project's skel config
/ArchCrateOS/build/profile/airootfs/root/          this project's build hook
profiledef.sh, efiboot, syslinux, ...            from releng
```

`profile/airootfs` is a standard directory, so this configuration enters the
ISO with the overlay; no separate file copies are needed.

### 3.4 Build the ISO

```bash
mkarchiso -v \
  -w /ArchCrateOS/build \
  -o /ArchCrateOS/out \
  /ArchCrateOS/build/profile
```

Expect 10 to 30 minutes.

### 3.5 Leave the container and restore ownership (host)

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

