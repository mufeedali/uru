# syntax=docker/dockerfile:1.7

ARG CHUNKAH_IMAGE=quay.io/coreos/chunkah@sha256:ff8b8b466a942ec6000445d4001fc661e2fc5a952ad9ee29b4de9ab09d1d1708
ARG BASE_IMAGE=quay.io/fedora/fedora-bootc:45

# Pinned upstream Armada OCI package stages (non-KDE subset; resolved by
# scripts/resolve-armada-refs.sh from build/armada-src at ARMADA_COMMIT).
ARG STEAM_BOOTSTRAP_REF
ARG FEX_REF
ARG FEX_ROOTFS_ARCHLINUX_REF
ARG MESA_REF
ARG MANGOHUD_REF
ARG GAMESCOPE_REF
ARG GAMESCOPE_SESSION_REF
ARG GAMESCOPE_SESSION_STEAM_REF
ARG PROTONTRICKS_REF
ARG KERNEL_REF
ARG INPUTPLUMBER_REF
ARG LIBSSC_REF
ARG HEXAGONRPC_REF
ARG FASTRPC_REF
ARG STEAMOS_MANAGER_REF
ARG NETWORKMANAGER_REF
ARG WPA_SUPPLICANT_REF
ARG WIREPLUMBER_REF
ARG SCX_SCHEDS_REF
ARG JUPITER_HW_SUPPORT_REF
ARG MESA_ANDROID_REF
ARG LEPTON_REF
ARG MESA_X86_REF
ARG EXTEST_REF
ARG QCOM_VA_DRIVER_REF
ARG ARMADA_AURORA_REF
ARG ARMADA_SPLASH_REF
ARG ARMADA_LOGOS_REF
ARG OPENABL_UPDATER_REF
ARG ARMADA_SSC_REF
ARG DTBLOADER_REF
ARG UMTP_RESPONDER_REF

# Uru's native Fedora 45 OCI package stages (built by packages.yml).
ARG MECHANIX_COMP_REF
ARG MECHANIX_LAUNCHER_REF
ARG MECHANIX_SESSION_REF
ARG MXBRIGHTNESSD_REF
ARG MXCLOCKD_REF
ARG MXCONFIG_REF
ARG MXPOWERD_REF
ARG AUDIO_TOPOLOGY_REF
ARG IWD_REF
ARG URU_LEDS_REF
ARG URU_UPDATE_REF
ARG MECHANIX_FLUTTER_ENGINE_REF
ARG MECHANIX_SETTINGS_REF
ARG USB_SIGNALLER_REF
ARG IIO_SENSOR_PROXY_REF
ARG STEAM_NOTIF_DAEMON_REF
ARG SCX_TOOLS_REF

FROM ${STEAM_BOOTSTRAP_REF} AS steam-bootstrap
FROM ${FEX_REF} AS fex
FROM ${FEX_ROOTFS_ARCHLINUX_REF} AS fex-rootfs-archlinux
FROM ${MESA_REF} AS mesa
FROM ${MANGOHUD_REF} AS mangohud
FROM ${GAMESCOPE_REF} AS gamescope
FROM ${GAMESCOPE_SESSION_REF} AS gamescope-session
FROM ${GAMESCOPE_SESSION_STEAM_REF} AS gamescope-session-steam
FROM ${PROTONTRICKS_REF} AS protontricks
FROM ${KERNEL_REF} AS kernel
FROM ${INPUTPLUMBER_REF} AS inputplumber
FROM ${LIBSSC_REF} AS libssc
FROM ${HEXAGONRPC_REF} AS hexagonrpc
FROM ${FASTRPC_REF} AS fastrpc
FROM ${STEAMOS_MANAGER_REF} AS steamos-manager
FROM ${NETWORKMANAGER_REF} AS networkmanager
FROM ${WPA_SUPPLICANT_REF} AS wpa_supplicant
FROM ${WIREPLUMBER_REF} AS wireplumber
FROM ${SCX_SCHEDS_REF} AS scx-scheds
FROM ${JUPITER_HW_SUPPORT_REF} AS jupiter-hw-support
FROM ${MESA_ANDROID_REF} AS mesa-android
FROM ${LEPTON_REF} AS lepton
FROM ${MESA_X86_REF} AS mesa-x86
FROM ${EXTEST_REF} AS extest
FROM ${QCOM_VA_DRIVER_REF} AS qcom-va-driver
FROM ${ARMADA_AURORA_REF} AS armada-aurora
FROM ${ARMADA_SPLASH_REF} AS armada-splash
FROM ${ARMADA_LOGOS_REF} AS armada-logos
FROM ${OPENABL_UPDATER_REF} AS openabl-updater
FROM ${ARMADA_SSC_REF} AS armada-ssc
FROM ${DTBLOADER_REF} AS dtbloader
FROM ${UMTP_RESPONDER_REF} AS umtp-responder

FROM ${MECHANIX_COMP_REF} AS mechanix-comp
FROM ${MECHANIX_LAUNCHER_REF} AS mechanix-launcher
FROM ${MECHANIX_SESSION_REF} AS mechanix-session
FROM ${MXBRIGHTNESSD_REF} AS mxbrightnessd
FROM ${MXCLOCKD_REF} AS mxclockd
FROM ${MXCONFIG_REF} AS mxconfig
FROM ${MXPOWERD_REF} AS mxpowerd
FROM ${AUDIO_TOPOLOGY_REF} AS audio-topology
FROM ${IWD_REF} AS iwd
FROM ${URU_LEDS_REF} AS uru-leds
FROM ${URU_UPDATE_REF} AS uru-update
FROM ${MECHANIX_FLUTTER_ENGINE_REF} AS mechanix-flutter-engine
FROM ${MECHANIX_SETTINGS_REF} AS mechanix-settings
FROM ${USB_SIGNALLER_REF} AS usb-signaller
FROM ${IIO_SENSOR_PROXY_REF} AS iio-sensor-proxy
FROM ${STEAM_NOTIF_DAEMON_REF} AS steam-notif-daemon
FROM ${SCX_TOOLS_REF} AS scx-tools

FROM docker.io/library/node:22-slim AS decky-build
WORKDIR /build/armada-control
COPY build/armada-src/decky/armada-control/package.json build/armada-src/decky/armada-control/package-lock.json ./
RUN npm ci
COPY build/armada-src/decky/armada-control/ ./
RUN npm test && npm run build
COPY build/armada-src/decky/shared/ /build/shared/
WORKDIR /build/armada-store
COPY build/armada-src/decky/armada-store/package.json build/armada-src/decky/armada-store/package-lock.json ./
RUN npm ci
COPY build/armada-src/decky/armada-store/ ./
RUN npm test && npm run build
WORKDIR /build/armada-emulation
COPY build/armada-src/decky/armada-emulation/package.json build/armada-src/decky/armada-emulation/package-lock.json ./
RUN npm ci
COPY build/armada-src/decky/armada-emulation/ ./
RUN npm test && npm run build

FROM scratch AS ctx
COPY build_files /build_files/
COPY system_files /system_files/
COPY integrations /integrations/
COPY scripts /scripts/
COPY build/armada-src/decky /armada/decky/
COPY build/armada-src/system_files /armada/system_files/
COPY build/armada-src/build_files/install-decky-plugin.sh /armada/build_files/install-decky-plugin.sh
COPY build/armada-src/build_files/verify-steam-bootstrap.py /armada/build_files/verify-steam-bootstrap.py
COPY build/armada-src/build_files/vendor/mkbootimg /armada/build_files/vendor/mkbootimg/

FROM ${BASE_IMAGE} AS uru-rootfs
ARG URU_VERSION=unknown
ARG URU_IMAGE_REGISTRY=ghcr.io/mufeedali/uru
LABEL org.opencontainers.image.version="${URU_VERSION}"

RUN --mount=type=bind,from=ctx,source=/,target=/ctx \
    --mount=type=bind,from=steam-bootstrap,source=/steam-bootstrap,target=/packages/steam-bootstrap \
    --mount=type=bind,from=fex,source=/rpms,target=/packages/fex \
    --mount=type=bind,from=fex-rootfs-archlinux,source=/rpms,target=/packages/fex-rootfs-archlinux \
    --mount=type=bind,from=mesa,source=/rpms,target=/packages/mesa \
    --mount=type=bind,from=mangohud,source=/rpms,target=/packages/mangohud \
    --mount=type=bind,from=gamescope,source=/rpms,target=/packages/gamescope \
    --mount=type=bind,from=gamescope-session,source=/rpms,target=/packages/gamescope-session \
    --mount=type=bind,from=gamescope-session-steam,source=/rpms,target=/packages/gamescope-session-steam \
    --mount=type=bind,from=protontricks,source=/rpms,target=/packages/protontricks \
    --mount=type=bind,from=kernel,source=/kernel,target=/packages/kernel \
    --mount=type=bind,from=inputplumber,source=/rpms,target=/packages/inputplumber \
    --mount=type=bind,from=libssc,source=/rpms,target=/packages/libssc \
    --mount=type=bind,from=hexagonrpc,source=/rpms,target=/packages/hexagonrpc \
    --mount=type=bind,from=fastrpc,source=/rpms,target=/packages/fastrpc \
    --mount=type=bind,from=steamos-manager,source=/rpms,target=/packages/steamos-manager \
    --mount=type=bind,from=networkmanager,source=/rpms,target=/packages/networkmanager \
    --mount=type=bind,from=wpa_supplicant,source=/rpms,target=/packages/wpa_supplicant \
    --mount=type=bind,from=wireplumber,source=/rpms,target=/packages/wireplumber \
    --mount=type=bind,from=scx-scheds,source=/rpms,target=/packages/scx-scheds \
    --mount=type=bind,from=jupiter-hw-support,source=/rpms,target=/packages/jupiter-hw-support \
    --mount=type=bind,from=mesa-android,source=/,target=/packages/mesa-android \
    --mount=type=bind,from=lepton,source=/rpms,target=/packages/lepton \
    --mount=type=bind,from=mesa-x86,source=/,target=/packages/mesa-x86 \
    --mount=type=bind,from=extest,source=/,target=/packages/extest \
    --mount=type=bind,from=qcom-va-driver,source=/rpms,target=/packages/qcom-va-driver \
    --mount=type=bind,from=armada-splash,source=/rpms,target=/packages/armada-splash \
    --mount=type=bind,from=armada-logos,source=/rpms,target=/packages/armada-logos \
    --mount=type=bind,from=armada-ssc,source=/rpms,target=/packages/armada-ssc \
    --mount=type=bind,from=openabl-updater,source=/rpms,target=/packages/openabl-updater \
    --mount=type=bind,from=dtbloader,source=/rpms,target=/packages/dtbloader \
    --mount=type=bind,from=umtp-responder,source=/rpms,target=/packages/umtp-responder \
    --mount=type=bind,from=armada-aurora,source=/rpms,target=/packages/armada-aurora \
    --mount=type=bind,from=decky-build,source=/build/armada-control/dist,target=/packages/decky-dist \
    --mount=type=bind,from=decky-build,source=/build/armada-store/dist,target=/packages/decky-store-dist \
    --mount=type=bind,from=decky-build,source=/build/armada-emulation/dist,target=/packages/decky-emulation-dist \
    --mount=type=bind,from=mechanix-comp,source=/,target=/packages/mechanix-comp \
    --mount=type=bind,from=mechanix-launcher,source=/,target=/packages/mechanix-launcher \
    --mount=type=bind,from=mechanix-session,source=/,target=/packages/mechanix-session \
    --mount=type=bind,from=mxbrightnessd,source=/,target=/packages/mxbrightnessd \
    --mount=type=bind,from=mxclockd,source=/,target=/packages/mxclockd \
    --mount=type=bind,from=mxconfig,source=/,target=/packages/mxconfig \
    --mount=type=bind,from=mxpowerd,source=/,target=/packages/mxpowerd \
    --mount=type=bind,from=audio-topology,source=/,target=/packages/audio-topology \
    --mount=type=bind,from=iwd,source=/,target=/packages/iwd \
    --mount=type=bind,from=uru-leds,source=/,target=/packages/uru-leds \
    --mount=type=bind,from=uru-update,source=/,target=/packages/uru-update \
    --mount=type=bind,from=mechanix-flutter-engine,source=/,target=/packages/mechanix-flutter-engine \
    --mount=type=bind,from=mechanix-settings,source=/,target=/packages/mechanix-settings \
    --mount=type=bind,from=usb-signaller,source=/,target=/packages/usb-signaller \
    --mount=type=bind,from=iio-sensor-proxy,source=/,target=/packages/iio-sensor-proxy \
    --mount=type=bind,from=steam-notif-daemon,source=/,target=/packages/steam-notif-daemon \
    --mount=type=bind,from=scx-tools,source=/,target=/packages/scx-tools \
    --mount=type=cache,dst=/var/cache \
    --mount=type=cache,dst=/var/log \
    --mount=type=tmpfs,dst=/tmp \
    mkdir -p /usr/lib/armada && \
    printf '%s\n' "${URU_VERSION}" >/usr/lib/armada/version && \
    URU_IMAGE_REGISTRY="${URU_IMAGE_REGISTRY}" /ctx/build_files/build.sh

RUN bootc container lint

FROM ${CHUNKAH_IMAGE} AS chunkah
ARG CHUNKAH_CONFIG_STR
RUN --mount=from=uru-rootfs,target=/chunkah,ro \
    /bin/bash -o pipefail -c ' \
        set -e; \
        start=${SECONDS}; \
        chunkah build --verbose --compressed --compression-level 6 \
            --arch arm64 --max-layers 128 --source-date-epoch 0 \
            --prune /sysroot/ \
            --label ostree.commit- --label ostree.final-diffid- \
            --config-str "${CHUNKAH_CONFIG_STR}" \
            --output oci:/run/src/chunked 2>&1 | tee /run/src/chunkah.log; \
        echo "Chunkah completed in $((SECONDS - start)) seconds" \
    '

FROM uru-rootfs AS uru
