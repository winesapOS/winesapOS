#!/bin/bash
# shellcheck disable=SC2086 disable=SC2164

set -x

WORK_DIR="${WORK_DIR:-/tmp}"
OUTPUT_DIR="${OUTPUT_DIR:-/output}"
CMD_PACMAN_INSTALL=(/usr/bin/pacman --noconfirm -S --needed)
CMD_AUR_INSTALL=(yay --noconfirm -S --removemake)
sudo tee -a /etc/makepkg.conf > /dev/null <<'EOF'
# Increase compilation speed.
MAKEFLAGS="-j $(nproc)"
# Fix for 'pacman-static' build failing on downloading 'zlib'.
# Error message:
# curl: (22) The requested URL returned error: 415
# https://github.com/winesapOS/winesapOS/issues/1206
DLAGENTS=('file::/usr/bin/curl -qgC - -o %o %u'
          'ftp::/usr/bin/curl -qgfC - --ftp-pasv --retry 5 --retry-delay 3 --retry-all-errors -o %o %u'
          'http::/usr/bin/curl -qgb "" -fLC - --retry 5 --retry-delay 3 --retry-all-errors -o %o %u'
          'https::/usr/bin/curl -qgb "" -fLC - --retry 5 --retry-delay 3 --retry-all-errors -o %o %u'
          'rsync::/usr/bin/rsync --no-motd -z %u %o'
          'scp::/usr/bin/scp -C %u %o')
EOF

# Fix Pacman 7 permissions.
sudo mkdir -p /var/cache/pacman/ /var/lib/pacman/
sudo chown -R root:alpm /var/cache/pacman/ /var/lib/pacman/
sudo chmod -R 775 /var/cache/pacman/ /var/lib/pacman/

WINESAPOS_REPO_SIGN="${WINESAPOS_REPO_SIGN:-false}"
if [[ "${WINESAPOS_REPO_SIGN}" == "true" ]]; then
    # Configure 'makepkg' to use the GPG key.
    echo 'PACKAGER="Luke Short <ekultails@gmail.com>"' | sudo tee -a /etc/makepkg.conf
    echo 'GPGKEY=1805E886BECCCEA99EDF55F081CA29E4A4B01239' | sudo tee -a /etc/makepkg.conf
    # Import the private key.
    echo "${WINESAPOS_REPO_GPG_PRIVATE_KEY}" | gpg --batch --import
    echo "allow-loopback-pinentry" >> ~/.gnupg/gpg-agent.conf
    echo "pinentry-mode loopback" >> ~/.gnupg/gpg.conf
    # Unlock GPG key.
    printf '%s' "${WINESAPOS_REPO_GPG_PASSWORD}" | gpg --batch --yes --pinentry-mode loopback --passphrase-fd 0 -K
fi

sudo pacman -S -y -y -u --noconfirm

# Archive packages from the Chaotic AUR repository.
# https://aur.chaotic.cx/
## Enable the repository first.
sudo pacman-key --init
sudo pacman-key --recv-keys 3056513887B78AEB --keyserver keyserver.ubuntu.com
sudo pacman-key --lsign-key 3056513887B78AEB
sudo pacman-key --recv-keys D6C9442437365605 --keyserver keyserver.ubuntu.com
sudo pacman-key --lsign-key D6C9442437365605
curl --location --remote-name 'https://cdn-mirror.chaotic.cx/chaotic-aur/chaotic-keyring.pkg.tar.zst' --output-dir "${WORK_DIR}"
sudo pacman --noconfirm -U "${WORK_DIR}"/chaotic-keyring.pkg.tar.zst
curl --location --remote-name 'https://cdn-mirror.chaotic.cx/chaotic-aur/chaotic-mirrorlist.pkg.tar.zst' --output-dir "${WORK_DIR}"
sudo pacman --noconfirm -U "${WORK_DIR}"/chaotic-mirrorlist.pkg.tar.zst
rm -f "${WORK_DIR}"/chaotic-*.pkg.tar.zst
echo "[chaotic-aur]
Include = /etc/pacman.d/chaotic-mirrorlist" | sudo tee -a /etc/pacman.conf
sudo pacman -S -y -y -y -u --noconfirm
## Download packages from the repository.
sudo rm -r -f /var/cache/pacman/pkg/*
pkg_name_all=(
  "coolercontrol" \
  "crudini" \
  "firefox-esr" \
  "game-devices-udev" \
  "goverlay-git" \
  "hfsprogs" \
  "krathalans-apparmor-profiles-git" \
  "ludusavi" \
  "mbpfan-git" \
  "mkinitcpio-firmware" \
  "oh-my-zsh-git" \
  "paru" \
  "polychromatic" \
  "python-iniparse-git" \
  "qdirstat" \
  "vkbasalt" \
  "lib32-vkbasalt" \
  "yay" \
  "xwayland-run-git" \
  "zerotier-gui-git" \
  "zfs-dkms" \
  "zfs-utils"
)
failed_builds=0
for pkg_name in "${pkg_name_all[@]}"; do
    if ! sudo pacman -S -w --noconfirm ${pkg_name}; then
        # shellcheck disable=SC2003
        failed_builds=$(expr ${failed_builds} + 1)
    else
        cp /var/cache/pacman/pkg/"${pkg_name}"* "${OUTPUT_DIR}"
    fi
done

# Install yay for helping install AUR build dependencies.
sudo -E "${CMD_PACMAN_INSTALL[@]}" base-devel binutils cmake curl dkms git make tar
export YAY_VER="13.0.1"
sudo -E curl --location --remote-name https://github.com/Jguer/yay/releases/download/v${YAY_VER}/yay_${YAY_VER}_x86_64.tar.gz
sudo -E tar -x -v -f yay_${YAY_VER}_x86_64.tar.gz
sudo -E mv yay_${YAY_VER}_x86_64/yay /usr/bin/yay
sudo rm -rf ./yay*

makepkg_build_failure_check() {
    # shellcheck disable=SC2010
    if ls -1 | grep pkg\.tar; then
        echo "${1} build PASSED"
    else
        # shellcheck disable=SC2003
        failed_builds=$(expr ${failed_builds} + 1)
        echo "${1} build FAILED"
    fi
}

# Usage: makepkg_fn <PACKAGE_NAME> [install|noinstall]
makepkg_fn() {
    cd "${WORK_DIR}"
    git clone "https://aur.archlinux.org/${1}.git"
    cd "${1}"
    if [[ "${2}" == "install" ]]; then
        makepkg -s --noconfirm -i
    else
        makepkg -s --noconfirm
    fi
    cp ./*.pkg.tar.* "${OUTPUT_DIR}"
    makepkg_build_failure_check "${1}"
}

# Usage: makepkg_local_fn [install|noop|noinstall]
makepkg_local_fn() {
    if [[ "${1}" == "install" ]]; then
        makepkg -s --noconfirm -i
    elif [[ "${1}" == "noop" ]]; then
        true
    else
        makepkg -s --noconfirm
    fi
    cp ./*.pkg.tar.* "${OUTPUT_DIR}"
    makepkg_build_failure_check "${1}"
}

# A proper git configuration is required to build some packages.
git config --global user.email "you@example.com"
git config --global user.name "Your Name"

cd "${WORK_DIR}"
makepkg_fn apfsprogs-git
makepkg_fn bmi260-dkms
# Manjaro provides this package but Arch Linux does not.
makepkg_fn calamares
makepkg_fn ceph-bin
makepkg_fn curl-static-bin
makepkg_fn dmemcg-booster
# "kcgroups-dmemcg" provides "plasma-foreground-booster-dmemcg".
makepkg_fn kcgroups-dmemcg
# Temporarily download a pre-built package while the upstream package is broken.
# https://github.com/winesapOS/winesapOS/issues/1256
#makepkg_fn gfs2-utils
mkdir "${WORK_DIR}"/gfs2-utils/
cd "${WORK_DIR}"/gfs2-utils/
curl --location --remote-name https://winesapos.lukeshort.cloud/repo/winesapos-4.6.0/x86_64/gfs2-utils-3.6.0-1-x86_64.pkg.tar.zst
makepkg_local_fn noop
makepkg_fn linux-apfs-rw-dkms-git
makepkg_fn linux-firmware-valve
# Remove source packages downloaded by the 'linux-firmware-valve' PKGBUILD.
rm -f ${OUTPUT_DIR}/linux-firmware-neptune* ${OUTPUT_DIR}/steamdeck-dsp-*
makepkg_fn minio
makepkg_fn nexusmods-app-bin
makepkg_fn oxp-sensors-dkms-git
makepkg_fn pifs-aya-git
makepkg_fn shelly-bin
makepkg_fn snapd
makepkg_fn ssdfs-tools

FATX_BRANCH="${FATX_BRANCH:-1.19-hotfixes}"
git clone --branch "${FATX_BRANCH}" https://github.com/winesapOS/aur-fatx
cd aur-fatx
makepkg_local_fn

# 'gamescope-session-git' is a build dependency of 'gamescope-session-steam-git' and 'opengamepadui-session-git'.
makepkg_fn gamescope-session-git install
makepkg_fn gamescope-session-steam-git
# 'powerstation' is a build dependencies of 'opengamepadui-bin'.
makepkg_fn powerstation-bin install
makepkg_fn opengamepadui-bin install
makepkg_fn opengamepadui-session-git

gpg --recv-keys F99FFE0FEAE999BD
gpg --recv-keys C1D15611B2E4720B
gpg --recv-keys 5CC908FDB71E12C2
gpg --recv-keys 216094DFD0CB81EF
gpg --recv-keys 783FCD8E58BCAFBA
gpg --recv-keys FC57E3CCACD99A78
gpg --recv-keys EF8FE99528B52FFD
gpg --recv-keys 528897B826403ADA
gpg --recv-keys E98E9B2D19C6C8BD
gpg --recv-keys 5848A18B8F14184B
gpg --recv-keys C040B508D63D2B36
gpg --recv-keys 356CE62C2B524099
gpg --recv-keys EA20F2DA97378973
gpg --recv-keys 64ED7B1DCCE71CB2
# Workaround temporary 'musl-gcc' build failure.
# https://github.com/winesapOS/winesapOS/issues/1185
export \
  CC="musl-gcc -fno-link-libatomic" \
  CXX="musl-gcc -fno-link-libatomic" \
  CFLAGS+=' -D_LARGEFILE64_SOURCE -fno-link-libatomic' \
  CXXFLAGS+=' -D_LARGEFILE64_SOURCE -fno-link-libatomic'
# 'pacman-static' is a build dependency of 'paru-static'.
makepkg_fn pacman-static install
unset CC CXX CFLAGS CXXFLAGS

# 'paru-static' requires 'rustup' (not 'rust').
if pacman -Q rust; then
    sudo pacman -R -d -d --noconfirm rust
fi
sudo -E "${CMD_PACMAN_INSTALL[@]}" rustup
# Define a default toolchain for 'rustup' to work.
rustup default stable
cd "${WORK_DIR}"
git clone https://github.com/winesapOS/aur-paru-static
cd aur-paru-static
makepkg_local_fn

# 'inputmodule-udev' is a dependency for 'inputmodule-control'.
makepkg_fn inputmodule-udev install
makepkg_fn inputmodule-control

# Temporarily download a pre-built package while the upstream package is being fixed.
# https://github.com/winesapOS/winesapOS/issues/911
#makepkg_fn aw87559-firmware
mkdir /tmp/aw87559-firmware/
cd /tmp/aw87559-firmware/
curl --location --remote-name https://winesapos.lukeshort.cloud/repo/winesapos-4.3.0//x86_64/aw87559-firmware-8.0.1.10-1-x86_64.pkg.tar.zst
makepkg_local_fn noop

# 'apple-bcm-firmware' from the T2 Linux project was replaced by 'apple-bcm-firmware-fetcher'.
# Download the original binary package.
# https://github.com/winesapOS/winesapOS/issues/1253
mkdir /tmp/apple-bcm-firmware/
cd /tmp/apple-bcm-firmware/
curl --location --remote-name https://github.com/MyMel2001/apple-broadcom-firmware-arch/raw/refs/heads/main/apple-bcm-firmware-14.0-1-any.pkg.tar.zst
makepkg_local_fn noop

git clone https://github.com/TheoBrigitte/pkgbuilds.git
cd pkgbuilds/tzupdate/
makepkg_local_fn

gpg --recv-keys ABAF11C65A2970B130ABE3C479BE3E4300411886
gpg --recv-keys 647F28654894E3BD457199BE38DBBDC86092693E
makepkg_fn linux-fsync-nobara-bin

# Temporarily download an older pre-built package while upstream is broken.
# https://github.com/winesapOS/winesapOS/issues/1207
#makepkg_fn gamescope-ogc-git
mkdir "${WORK_DIR}"/gamescope-ogc-git/
cd "${WORK_DIR}"/gamescope-ogc-git/
if ! curl --location --remote-name https://winesapos.lukeshort.cloud/repo/winesapos-rolling_2026-07-01T04%3A33%3A35%2B00%3A00/x86_64/gamescope-ogc-git-3.16.19.r57.g4a55229-1-x86_64.pkg.tar.zst; then
    # shellcheck disable=SC2003
    failed_builds=$(expr ${failed_builds} + 1)
fi
if ! curl --location --remote-name https://winesapos.lukeshort.cloud/repo/winesapos-rolling_2026-07-01T04%3A33%3A35%2B00%3A00/x86_64/gamescope-ogc-git-debug-3.16.19.r57.g4a55229-1-x86_64.pkg.tar.zst; then
    # shellcheck disable=SC2003
    failed_builds=$(expr ${failed_builds} + 1)
fi
cp ./*.pkg.tar.* "${OUTPUT_DIR}"

"${CMD_AUR_INSTALL[@]}" oras
mkdir "${WORK_DIR}"/linux-ogc/
cd "${WORK_DIR}"/linux-ogc/
oras pull ghcr.io/opengamingcollective/kernel-packages-arch:latest
cp ./*.pkg.tar.* "${OUTPUT_DIR}"
makepkg_build_failure_check linux-ogc

WINESAPOS_REPO_BUILD_LINUX_GIT="${WINESAPOS_REPO_BUILD_LINUX_GIT:-false}"
if [[ "${WINESAPOS_REPO_BUILD_LINUX_GIT}" == "true" ]]; then
    # Import keys from the two main Linux kernel maintainers:
    ## Linus Torvalds:
    gpg --recv-keys 79BE3E4300411886
    ## Greg Kroah-Hartman:
    gpg --recv-keys 38DBBDC86092693E
    cd "${WORK_DIR}"
    git clone https://aur.archlinux.org/linux-git.git
    cd linux-git
    makepkg -s --noconfirm
    cp ./*.pkg.tar.zst "${OUTPUT_DIR}"
    makepkg_build_failure_check linux-git
fi

WINESAPOS_REPO_BUILD_MESA_GIT="${WINESAPOS_REPO_BUILD_MESA_GIT:-false}"
if [[ "${WINESAPOS_REPO_BUILD_MESA_GIT}" == "true" ]]; then
    cd "${WORK_DIR}"
    git clone https://aur.archlinux.org/mesa-git.git
    cd mesa-git
    makepkg -s --noconfirm
    cp ./*.pkg.tar.zst "${OUTPUT_DIR}"
    makepkg_build_failure_check mesa-git
    cd "${WORK_DIR}"
    git clone https://aur.archlinux.org/lib32-mesa-git.git
    cd lib32-mesa-git
    makepkg -s --noconfirm
    cp ./*.pkg.tar.zst "${OUTPUT_DIR}"
    makepkg_build_failure_check lib32-mesa-git
fi

if [[ "${WINESAPOS_REPO_SIGN}" == "true" ]]; then
    cd "${OUTPUT_DIR}"
    # shellcheck disable=SC2010
    for pkg in $(ls -1 | grep -v -P "\.(log|txt)$"); do
        gpg --batch --yes --passphrase "${WINESAPOS_REPO_GPG_PASSWORD}" --detach-sign "${pkg}"
    done
fi

# Build Pacman repository metadata.
WINESAPOS_REPO_BUILD_ROLLING="${WINESAPOS_REPO_BUILD_ROLLING:-false}"
if [[ "${WINESAPOS_REPO_BUILD_ROLLING}" == "true" ]]; then
    if [[ "${WINESAPOS_REPO_SIGN}" == "true" ]]; then
        # All packages use zstd compression except for 'pacman-static' which uses xz.
        if ! repo-add --sign --key 1805E886BECCCEA99EDF55F081CA29E4A4B01239 "${OUTPUT_DIR}"/winesapos-rolling.db.tar.gz "${OUTPUT_DIR}"/*pkg.tar.xz "${OUTPUT_DIR}"/*pkg.tar.zst; then
            # shellcheck disable=SC2003
            failed_builds=$(expr ${failed_builds} + 1)
        fi
    else
        if ! repo-add "${OUTPUT_DIR}"/winesapos-rolling.db.tar.gz "${OUTPUT_DIR}"/*pkg.tar.xz "${OUTPUT_DIR}"/*pkg.tar.zst; then
            # shellcheck disable=SC2003
            failed_builds=$(expr ${failed_builds} + 1)
        fi
    fi
else
    if [[ "${WINESAPOS_REPO_SIGN}" == "true" ]]; then
        if ! repo-add --sign --key 1805E886BECCCEA99EDF55F081CA29E4A4B01239 "${OUTPUT_DIR}"/winesapos.db.tar.gz "${OUTPUT_DIR}"/*pkg.tar.xz "${OUTPUT_DIR}"/*pkg.tar.zst; then
            # shellcheck disable=SC2003
            failed_builds=$(expr ${failed_builds} + 1)
        fi
    else
        if ! repo-add "${OUTPUT_DIR}"/winesapos.db.tar.gz"${OUTPUT_DIR}"/*pkg.tar.xz "${OUTPUT_DIR}"/*pkg.tar.zst; then
            # shellcheck disable=SC2003
            failed_builds=$(expr ${failed_builds} + 1)
        fi
    fi
fi

echo "${failed_builds}" > "${OUTPUT_DIR}/winesapos-build-repo_exit-code.txt"
ls -lah "${OUTPUT_DIR}"
exit "${failed_builds}"
