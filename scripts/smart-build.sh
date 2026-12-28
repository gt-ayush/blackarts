#!/usr/bin/env bash
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
OUT_DIR="$REPO_ROOT/output"
GIT_CLONE_DEPTH=1
BUILD_EXTERNAL="${BUILD_EXTERNAL:-0}"

mkdir -p "$OUT_DIR"

if [ "${USE_CONTAINER:-0}" = "1" ]; then
    CONTAINER_RUNTIME=""
    if command -v podman >/dev/null 2>&1; then
        CONTAINER_RUNTIME="podman"
    elif command -v docker >/dev/null 2>&1; then
        CONTAINER_RUNTIME="docker"
    else
        echo "[ERROR] USE_CONTAINER=1 but neither podman nor docker is installed."
        exit 1
    fi

    echo "[CONTAINER] Re-executing inside artixlinux/artixlinux:latest via $CONTAINER_RUNTIME"
    exec "$CONTAINER_RUNTIME" run --rm --privileged \
        -e GPG_FINGERPRINT="${GPG_FINGERPRINT:-}" \
        -e GPG_PASSPHRASE="${GPG_PASSPHRASE:-}" \
        -e BUILD_EXTERNAL="$BUILD_EXTERNAL" \
        -e USE_CONTAINER=0 \
        -v "$REPO_ROOT:/sarchy-repo:z" \
        -w /sarchy-repo \
        artixlinux/artixlinux:latest \
        /bin/bash -c "./scripts/smart-build.sh"
fi

if [ -z "${GPG_FINGERPRINT:-}" ]; then
    GPG_FINGERPRINT="$(gpg --list-secret-keys --with-colons 2>/dev/null | awk -F: '/^fpr:/ {print $10; exit}')"
    export GPG_FINGERPRINT
fi

if [ -z "${GPG_FINGERPRINT}" ]; then
    echo "[ERROR] GPG_FINGERPRINT is not set."
    exit 1
fi

BUILDER_HOME="$HOME"
if [ "$(id -u)" = "0" ]; then
    if ! id -u builder >/dev/null 2>&1; then
        useradd -m -G wheel builder
        printf 'builder ALL=(ALL) NOPASSWD: ALL\n' > /etc/sudoers.d/builder
        chmod 0440 /etc/sudoers.d/builder
    fi
    BUILDER_HOME="/home/builder"
    chown -R builder:builder "$REPO_ROOT/packages" "$OUT_DIR"

    # Share imported root GPG keyring with builder if present
    if [ -d /root/.gnupg ] && [ ! -d "$BUILDER_HOME/.gnupg" ]; then
        cp -a /root/.gnupg "$BUILDER_HOME/.gnupg"
        chown -R builder:builder "$BUILDER_HOME/.gnupg"
        chmod 700 "$BUILDER_HOME/.gnupg"
    fi
    SUDO=(sudo -u builder env "HOME=$BUILDER_HOME" "GNUPGHOME=$BUILDER_HOME/.gnupg")
else
    SUDO=()
fi

run_makepkg() { "${SUDO[@]}" makepkg "$@"; }
run_git_clone() { "${SUDO[@]}" git clone --depth "$GIT_CLONE_DEPTH" "$@"; }

move_artifacts() {
    local src_dir="$1"
    shopt -s nullglob
    local files=("$src_dir"/*.pkg.tar.zst "$src_dir"/*.pkg.tar.zst.sig)
    if [ ${#files[@]} -eq 0 ]; then
        return 1
    fi
    mv -f "${files[@]}" "$OUT_DIR/"
}

for pkg_dir in "$REPO_ROOT"/packages/*; do
    [ -d "$pkg_dir" ] || continue
    [ -f "$pkg_dir/PKGBUILD" ] || continue
    pkg_name="$(basename "$pkg_dir")"

    echo "=========================================="
    echo "Building package: $pkg_name"
    echo "=========================================="

    if (cd "$pkg_dir" && run_makepkg -s --sign --key "$GPG_FINGERPRINT" --noconfirm); then
        move_artifacts "$pkg_dir"
        echo "[SUCCESS] Built $pkg_name via standard PKGBUILD"
        continue
    fi

    echo "[WARNING] Standard build failed for $pkg_name. Attempting upstream Git fallback..."
    (cd "$pkg_dir" && rm -rf src pkg ./*.tar.* ./*.zip)

    UPSTREAM_GIT=""
    if [ -f "$pkg_dir/upstream.url" ]; then
        UPSTREAM_GIT="$(tr -d '[:space:]' < "$pkg_dir/upstream.url")"
    else
        RAW_URL="$(grep -E '^url=' "$pkg_dir/PKGBUILD" | head -n1 | cut -d'=' -f2- | tr -d "\"'")"
        if [[ "$RAW_URL" == *"github.com"* || "$RAW_URL" == *"gitlab.com"* ]]; then
            UPSTREAM_GIT="${RAW_URL%.git}.git"
        fi
    fi

    if [ -z "$UPSTREAM_GIT" ]; then
        echo "[ERROR] No upstream Git URL found for $pkg_name. Skipping."
        continue
    fi

    FALLBACK_DIR="/tmp/fallback-$pkg_name"
    rm -rf "$FALLBACK_DIR"
    if ! run_git_clone "$UPSTREAM_GIT" "$FALLBACK_DIR"; then
        echo "[FAILED] Git clone failed for $pkg_name ($UPSTREAM_GIT)"
        continue
    fi

    if [ -f "$FALLBACK_DIR/PKGBUILD" ]; then
        sed -i -E "s/'(lib)?systemd'//g; s/\"(lib)?systemd\"//g" "$FALLBACK_DIR/PKGBUILD"
        if (cd "$FALLBACK_DIR" && run_makepkg -s --skipinteg --sign --key "$GPG_FINGERPRINT" --noconfirm); then
            move_artifacts "$FALLBACK_DIR"
            echo "[SUCCESS] Built $pkg_name via upstream Git fallback!"
            continue
        fi
    fi

    echo "[FAILED] Both standard and Git fallback builds failed for $pkg_name."
done

if [ "$BUILD_EXTERNAL" = "1" ] && [ -f "$REPO_ROOT/external.repos" ]; then
    while IFS= read -r repo_url || [ -n "$repo_url" ]; do
        repo_url="${repo_url%$'\r'}"
        repo_url="${repo_url#"${repo_url%%[![:space:]]*}"}"
        repo_url="${repo_url%"${repo_url##*[![:space:]]}"}"
        [ -z "$repo_url" ] && continue
        case "$repo_url" in '#'*) continue ;; esac

        pkg_name="$(basename "$repo_url" .git)"
        tmp_dir="/tmp/external-$pkg_name"
        rm -rf "$tmp_dir"
        if ! run_git_clone "$repo_url" "$tmp_dir"; then
            echo "[FAILED] External git clone failed for $pkg_name ($repo_url)"
            continue
        fi
        if (cd "$tmp_dir" && run_makepkg -s --sign --key "$GPG_FINGERPRINT" --noconfirm); then
            move_artifacts "$tmp_dir"
            echo "[SUCCESS] Built external $pkg_name"
        else
            echo "[FAILED] External build failed for $pkg_name"
        fi
    done < "$REPO_ROOT/external.repos"
fi

echo "=========================================="
echo "All builds complete."
echo "=========================================="
ls -la "$OUT_DIR/"