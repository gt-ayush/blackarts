#!/usr/bin/env bash
# ==============================================================================
# blackarts-pkg-test-podman.sh
# Test the GitHub Actions workflow locally using Podman
# Mimics the .github/workflows/build-repo.yml exactly
# ==============================================================================
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
CONTAINER_IMAGE="artixlinux/artixlinux:base-devel"

echo "========================================="
echo "Blackarts Package Repository - Local Test"
echo "========================================="
echo "Repo: $REPO_ROOT"
echo "Container: $CONTAINER_IMAGE"
echo ""

# Check if podman is available
if ! command -v podman &>/dev/null; then
    echo "ERROR: podman not found. Install it first."
    exit 1
fi

# Check if GPG key exists locally
if ! gpg --list-secret-keys --with-colons 2>/dev/null | grep -q '^fpr:'; then
    echo "WARNING: No GPG secret key found locally."
    echo "  Generate one: gpg --full-generate-key"
    echo "  Export fingerprint: gpg --list-secret-keys --with-colons | grep fpr | head -1"
    echo ""
    read -p "Continue anyway? (y/N): " -r
    if [[ ! "$REPLY" =~ ^[Yy]$ ]]; then
        exit 1
    fi
fi

# Build the container image tag locally (just ensure it's available)
echo "[1/6] Pulling Artix base image..."
podman pull "$CONTAINER_IMAGE" 2>&1 | tail -3 || {
    echo "WARNING: Could not pull $CONTAINER_IMAGE. You may need to run this on Artix Linux directly."
}

# Run the build inside the container
echo ""
echo "[2/6] Running build inside Podman container..."
podman run --rm --privileged \
    -e GPG_PRIVATE_KEY="${GPG_PRIVATE_KEY:-}" \
    -e GPG_FINGERPRINT="${GPG_FINGERPRINT:-}" \
    -e GH_TOKEN="${GH_TOKEN:-}" \
    -v "$REPO_ROOT:/sarchy-repo:z" \
    -w /sarchy-repo \
    "$CONTAINER_IMAGE" \
    /bin/bash -c '
        set -euo pipefail

        echo "=== Step 1: Install build dependencies ==="
        pacman -Sy --noconfirm --needed base-devel git sudo gnupg tar zstd github-cli

        echo ""
        echo "=== Step 2: Import GPG key ==="
        if [ -n "${GPG_PRIVATE_KEY:-}" ] && [ -n "${GPG_FINGERPRINT:-}" ]; then
            mkdir -p /root/.gnupg && chmod 700 /root/.gnupg
            echo "$GPG_PRIVATE_KEY" | base64 -d | gpg --batch --import
            echo "${GPG_FINGERPRINT}:6:" | gpg --batch --import-ownertrust
            echo "GPG key imported."
        else
            echo "WARNING: No GPG secrets provided. Skipping GPG import."
        fi

        echo ""
        echo "=== Step 3: Build all packages ==="
        useradd -m builder 2>/dev/null || true
        echo "builder ALL=(ALL) NOPASSWD: ALL" >> /etc/sudoers
        chown -R builder:builder /sarchy-repo 2>/dev/null || true

        for pkgdir in packages/*/; do
            [ -f "${pkgdir}PKGBUILD" ] || continue
            echo "Building ${pkgdir}..."
            su - builder -c "cd \"${PWD}/${pkgdir}\" && makepkg -s --noconfirm --noprogressbar" || echo "WARNING: Failed to build ${pkgdir}"
        done

        echo ""
        echo "=== Step 4: Move packages to repo root ==="
        find packages -name "*.pkg.tar.zst" -exec mv {} . \;
        echo "Built packages:"
        ls -la *.pkg.tar.zst 2>/dev/null || echo "  (none yet)"

        echo ""
        echo "=== Step 5: Create signed repository database ==="
        if [ -n "${GPG_FINGERPRINT:-}" ] && [ -n "*.pkg.tar.zst" ]; then
            repo-add --sign --key "${GPG_FINGERPRINT}" blackarts.db.tar.gz *.pkg.tar.zst

            for f in blackarts.db blackarts.db.sig blackarts.files blackarts.files.sig; do
                src="${f/blackarts.db/blackarts.db.tar.gz}"
                src="${src/blackarts.files/blackarts.files.tar.gz}"
                [ -e "$src" ] || continue
                rm -f "$f"
                cp "$src" "$f"
            done

            echo "Repository database created:"
            ls -la blackarts.db* blackarts.files* 2>/dev/null || echo "  (none yet)"
        else
            echo "WARNING: Missing GPG key or no packages to build database."
        fi

        echo ""
        echo "=== Step 6: Show all files ==="
        ls -la
    ' 2>&1

echo ""
echo "========================================="
echo "Test complete!"
echo "========================================="
echo ""
echo "If build succeeded, you should see:"
echo "  - .pkg.tar.zst files in the repo root"
echo "  - blackarts.db.tar.gz, blackarts.db, blackarts.db.sig"
echo ""
echo "To test without GPG (just build packages):"
echo "  GPG_PRIVATE_KEY= GPG_FINGERPRINT= $0"
echo ""
