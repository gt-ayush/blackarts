# Blackarts Package Repository

Official package repository for **Blackarts Linux**.

## Installation

Add to `/etc/pacman.conf`:

```ini
[blackarts]
SigLevel = Optional TrustAll
Server = https://github.com/gt-ayush/blackarts/releases/download/rolling/
```

Then:

```bash
sudo pacman -Sy
```

## Package Repository Structure

This repository uses GitHub Releases as a pacman package repository:

- **`rolling`** release tag = latest packages
- Each release contains `.pkg.tar.zst` files + `blackarts.db.tar.gz` database
- Users point `pacman.conf` at the release URL

## Adding Packages

Packages are built automatically via GitHub Actions on push to `main`.

To add a new package:
1. Add `PKGBUILD` to `packages/`
2. Commit and push
3. GitHub Actions builds, signs, and publishes to the `rolling` release

## License

See `LICENSE` file.
