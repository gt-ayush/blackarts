#!/usr/bin/env bash
# ==============================================================================
# blackarts-pkg-test-podman.sh
# Local Podman smoke test for building & signing blackarts packages/DB
# ==============================================================================
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
CONTAINER_IMAGE="${CONTAINER_IMAGE:-archlinux:base}"

echo "========================================="
echo "Blackarts Package Repository - Local Test"
echo "========================================="
echo "Repo:      $REPO_ROOT"
echo "Container: $CONTAINER_IMAGE"
echo ""

if ! command -v podman &>/dev/null; then
    echo "ERROR: podman not found. Install it first."
    exit 1
fi

if ! gpg --list-secret-keys --with-colons 2>/dev/null | grep -q '^fpr:'; then
    echo "WARNING: No GPG secret key found on host."
    echo "  Generate one: gpg --full-generate-key"
    echo "  Export base64: gpg --export-secret-keys --armor <FPR> | base64 -w0"
    echo ""
    read -rp "Continue anyway? (y/N): " REPLY
    if [[ ! "$REPLY" =~ ^[Yy]$ ]]; then
        exit 1
    fi
fi

echo "[1/6] Pulling container image..."
podman pull "$CONTAINER_IMAGE" 2>&1 | tail -n 3 || {
    echo "WARNING: Could not pull $CONTAINER_IMAGE."
}

echo ""
echo "[2/6] Running build inside Podman container..."
podman run --rm --privileged \
    -e GPG_PRIVATE_KEY="${GPG_PRIVATE_KEY:-}" \
    -e GPG_FINGERPRINT="${GPG_FINGERPRINT:-}" \
    -e GH_TOKEN="${GH_TOKEN:-}" \
    -e GNUPGHOME="/root/.gnupg" \
    -v "$REPO_ROOT:/work:z" \
    -w /work \
    "$CONTAINER_IMAGE" \
    /bin/bash -c '
        set -euo pipefail

        echo "=== Step 1: Install build dependencies ==="
        pacman -Syu --noconfirm --needed base-devel git sudo gnupg tar zstd github-cli

        echo ""
        echo "=== Step 2: Import GPG key ==="
        gpg_ready=false
        if [ -n "${GPG_PRIVATE_KEY:-}" ] && [ -n "${GPG_FINGERPRINT:-}" ]; then
            mkdir -p "$GNUPGHOME" && chmod 700 "$GNUPGHOME"
            printf "%s" "$GPG_PRIVATE_KEY" | base64 -d | gpg --batch --import
            printf "%s:6:\n" "$GPG_FINGERPRINT" | gpg --batch --import-ownertrust
            gpg_ready=true
            echo "GPG key imported."
        else
            echo "WARNING: No GPG secrets provided. Skipping GPG import."
        fi

        echo ""
        echo "=== Step 3: Build all packages in isolated dir ==="
        useradd -m -s /bin/bash builder 2>/dev/null || true
        echo "builder ALL=(ALL) NOPASSWD: ALL" > /etc/sudoers.d/builder
        chmod 440 /etc/sudoers.d/builder

        rm -rf /tmp/pkgbuild-out && mkdir -p /tmp/pkgbuild-out
        chown -R builder:builder /tmp/pkgbuild-out

        shopt -s nullglob
        for pkgdir in packages/*/; do
            [ -f "${pkgdir}PKGBUILD" ] || continue
            echo "Building ${pkgdir}..."
            cp -r "$pkgdir" "/tmp/pkgbuild-out/$(basename "$pkgdir")"
            chown -R builder:builder "/tmp/pkgbuild-out/$(basename "$pkgdir")"
            su - builder -c "cd \"/tmp/pkgbuild-out/$(basename "$pkgdir")\" && makepkg -s --noconfirm --noprogressbar" \
                || echo "WARNING: Failed to build ${pkgdir}"
        done

        echo ""
        echo "=== Step 4: Stage built packages into /work/dist ==="
        mkdir -p /work/dist
        find /tmp/pkgbuild-out -type f \( -name "*.pkg.tar.zst" -o -name "*.pkg.tar.zst.sig" \) -exec cp -f {} /work/dist/ \;

        cd /work/dist
        pkgs=(*.pkg.tar.zst)
        echo "Built packages: ${pkgs[*]:-<none>}"

        echo ""
        echo "=== Step 5: Create repository database ==="
        if [ ${#pkgs[@]} -gt 0 ]; then
            rm -f blackarts.db blackarts.db.sig blackarts.db.tar.gz blackarts.db.tar.gz.sig \
                  blackarts.files blackarts.files.sig blackarts.files.tar.gz blackarts.files.tar.gz.sig

            if [ "$gpg_ready" = "true" ]; then
                for pkg in "${pkgs[@]}"; do
                    [ -f "${pkg}.sig" ] || gpg --batch --yes --detach-sign --local-user "$GPG_FINGERPRINT" "$pkg"
                done
                repo-add --sign --key "$GPG_FINGERPRINT" blackarts.db.tar.gz "${pkgs[@]}"
            else
                repo-add blackarts.db.tar.gz "${pkgs[@]}"
            fi

            for base in blackarts.db blackarts.files; do
                src="${base}.tar.gz"
                [ -f "$src" ] || continue
                tmp_copy="$(mktemp)"
                cp -L "$src" "$tmp_copy"
                rm -f "$base"
                mv "$tmp_copy" "$base"

                if [ -f "${src}.sig" ]; then
                    tmp_sig="$(mktemp)"
                    cp -L "${src}.sig" "$tmp_sig"
                    rm -f "${base}.sig"
                    mv "$tmp_sig" "${base}.sig"
                fi
            done
        else
            echo "WARNING: No packages built; skipping DB creation."
        fi

        echo ""
        echo "=== Step 6: Output files ==="
        ls -lh /work/dist
    ' 2>&1

echo ""
echo "========================================="
echo "Test complete! Artifacts are in: $REPO_ROOT/dist"
echo "========================================="
echo "To test without GPG: GPG_PRIVATE_KEY= GPG_FINGERPRINT= $0"