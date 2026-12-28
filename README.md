# Blackarts Package Repository

Official package repository for **Blackarts Linux**.

## Quick Install (One-Command Setup)

Paste this into an Arch, Artix, or BlackArch terminal to add `[blackarts]` to `/etc/pacman.conf` (skips if already present) and sync:

```bash
grep -q '^\[blackarts\]' /etc/pacman.conf || printf '\n[blackarts]\nSigLevel = Required DatabaseOptional\nServer = [https://github.com/gt-ayush/blackarts/releases/download/rolling/](https://github.com/gt-ayush/blackarts/releases/download/rolling/)\n' | sudo tee -a /etc/pacman.conf >/dev/null && sudo pacman -Syy
```

## Installation

Add to `/etc/pacman.conf`:

```ini
[blackarts]
SigLevel = Optional TrustAll
Server = [https://github.com/gt-ayush/blackarts/releases/download/rolling/](https://github.com/gt-ayush/blackarts/releases/download/rolling/)
```

Then:

```bash
sudo pacman -Sy
```

### Keyring Bootstrap & Verification

Once the repo is configured, import and locally sign the repository signing key (`BA492ABDFDA5BC4E`), then install `blackarts-keyring`:

```bash
sudo pacman-key --recv-keys BA492ABDFDA5BC4E && \
sudo pacman-key --lsign-key BA492ABDFDA5BC4E && \
sudo pacman -S blackarts-keyring
```

> **Note:** `SigLevel = Optional TrustAll` works for a quick smoke test, while `Required DatabaseOptional` + `blackarts-keyring` is recommended once bootstrapped.

## Package Repository Structure

This repository uses GitHub Releases as a pacman package repository:

- **`rolling`** release tag = latest packages
- Each release contains `.pkg.tar.zst` files + `blackarts.db.tar.gz` database (along with detached `.sig` files, `blackarts.db`, `blackarts.files`, and `blackarts.files.tar.gz`)
- Users point `pacman.conf` at the release URL
- **Delta sync & pruning** — `sync-rolling.yml` merges external `external.repos` releases with local `packages/` artifacts, uses `vercmp` to drop superseded versions, skips rebuilds/uploads when nothing changed, and deletes stale release assets
- **GPG signing** — packages and databases are signed in CI using `GNUPGHOME` and the repository signing key

## Adding Packages

Packages are built automatically via GitHub Actions on push to `main`.

To add a new package:
1. Add `PKGBUILD` to `packages/` (or add an upstream repo URL to `external.repos`)
2. Commit and push
3. GitHub Actions builds, signs, and publishes to the `rolling` release

## License

See `LICENSE` file.
