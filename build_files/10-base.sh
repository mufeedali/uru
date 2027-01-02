#!/bin/bash
set -euxo pipefail

# Fedora 45 base, hardware/gaming dependencies, Wayland/Mechanix runtime
# libraries, multimedia codecs, and Flatpak/Bazaar.

excludes=(
    plymouth
    power-profiles-daemon
    tuned
    tuned-ppd
    plasma-*
    kwin*
    powerdevil*
    sddm*
)

base_pkgs=(
    blas
    bzip2-libs
    glibc-langpack-en
    lapack
    libxcrypt-compat
    newt
    polkit
    sudo

    # Bootloader
    systemd-boot-unsigned

    # Radio
    bluez
    # Sending files over Bluetooth from mechanix-settings
    bluez-obexd
    NetworkManager
    NetworkManager-wifi
    wpa_supplicant
    # SSH over USB-C
    dnsmasq
    openssh-server

    # Hardware & firmware
    dracut
    dracut-config-generic
    upower
    atheros-firmware
    qcom-firmware

    # CLI utilities
    binutils
    btop
    btrfs-progs
    cabextract
    curl
    distrobox
    evtest
    fuse
    gdisk
    git
    htop
    jq
    lsb_release
    lsof
    parted
    python-unversioned-command
    python3-gobject
    python3-websocket-client
    rsync
    tailscale
    unzip
    wireguard-tools
    xz

    # Audio (wireplumber comes from Armada's patched RPM in 20-armada.sh)
    alsa-lib
    alsa-ucm
    alsa-utils
    pipewire
    pipewire-alsa
    pipewire-pulseaudio
    pipewire-utils
    pulseaudio-utils
    sound-theme-freedesktop

    # Graphics (mesa comes from Armada's patched RPM in 20-armada.sh)
    openal-soft
    SDL2_gfx
    SDL2_image
    SDL2_ttf
    sdl2-compat
    vulkan-loader
    vulkan-tools

    # FEX dependencies
    erofs-fuse
    erofs-utils
    fuse-libs
    fuse-overlayfs
    squashfs-tools
    squashfuse

    # Steam extras
    steam-devices
    steam-notif-daemon
)

desktop_pkgs=(
    # Display manager & seat management (Mechanix greeter runs under greetd)
    greetd
    seatd

    # Session, keyring & portals
    dbus-broker
    dbus-x11
    desktop-file-utils
    git-credential-oo7
    oo7-cli
    oo7-daemon
    oo7-portal
    pam_oo7
    xdg-desktop-portal
    xdg-desktop-portal-gtk
    xdg-desktop-portal-wlr
    xdg-terminal-exec
    xdg-user-dirs

    # Mechanix runtime libraries & keyboard dictionaries (nfpm RPMs do not
    # auto-generate ELF shared-library Requires)
    dbus-libs
    hunspell
    hunspell-en-US
    libdrm
    libinput
    libseat
    libwayland-client
    libwayland-cursor
    libwayland-egl
    libwayland-server
    libxkbcommon
    mesa-libEGL
    mesa-libGLES
    mesa-libgbm
    pam
    pulseaudio-libs

    # GTK / toolkit support (armada-tools, portals, Steam dialogs, icons)
    adwaita-icon-theme
    gtk2
    gtk4
    hicolor-icon-theme
    libadwaita
    libappindicator
    libdbusmenu-gtk3
    xorg-x11-server-Xwayland
    zenity

    # SMB
    libsmbclient
    cifs-utils

    # Handheld desktop essentials (other apps install via Flatpak / Bazaar)
    foot
    waydroid
    wl-clipboard
    wlr-randr

    # Fonts (NotoSansMono-SemiBold.ttf is also required by armada-splash). Without a serif
    # font, fontconfig answers serif requests with Font Awesome's icon glyphs.
    fontawesome-fonts-all
    google-noto-color-emoji-fonts
    google-noto-sans-arabic-vf-fonts
    google-noto-sans-cjk-fonts
    google-noto-sans-devanagari-vf-fonts
    google-noto-sans-hebrew-vf-fonts
    google-noto-sans-mono-fonts
    google-noto-sans-thai-vf-fonts
    google-noto-sans-vf-fonts
    google-noto-serif-vf-fonts
    jetbrains-mono-fonts
)

dnf5 -y install --refresh --nogpgcheck \
    --repofrompath 'terra,https://repos.fyralabs.com/terra$releasever' \
    terra-release

dnf5 -y install --refresh --setopt=install_weak_deps=False \
    "${excludes[@]/#/--exclude=}" "${base_pkgs[@]}" "${desktop_pkgs[@]}"

# Multimedia codecs (negativo17 + remaining Fedora gstreamer plugins)
dnf5 -y install --setopt=install_weak_deps=False \
    --repofrompath 'negativo-multimedia,https://negativo17.org/repos/multimedia/fedora-$releasever/$basearch/' \
    --setopt=negativo-multimedia.gpgcheck=0 \
    --setopt=negativo-multimedia.repo_gpgcheck=0 \
    ffmpeg \
    ffmpeg-libs \
    gstreamer1-plugin-libav \
    gstreamer1-plugins-ugly \
    libavcodec \
    libfdk-aac \
    libldac

dnf5 -y install --setopt=install_weak_deps=False \
    gstreamer1-plugin-dav1d \
    gstreamer1-plugin-openh264 \
    gstreamer1-plugins-bad-free \
    gstreamer1-plugins-good

# Flatpak & Bazaar (without KDE's krunner-bazaar)
dnf5 -y install --setopt=install_weak_deps=False \
    --repofrompath 'copr-ublue-os-packages,https://download.copr.fedorainfracloud.org/results/ublue-os/packages/fedora-$releasever-$basearch/' \
    --setopt=copr-ublue-os-packages.gpgcheck=0 \
    --setopt=copr-ublue-os-packages.repo_gpgcheck=0 \
    bazaar \
    flatpak

mkdir -p /etc/flatpak/remotes.d
curl --retry 3 --retry-connrefused --retry-all-errors -fsSL -o /etc/flatpak/remotes.d/flathub.flatpakrepo \
    https://dl.flathub.org/repo/flathub.flatpakrepo
