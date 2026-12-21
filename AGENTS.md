# trueblocks-core

- **Making a release:** follow [RELEASING.md](RELEASING.md). Releases are made only with `scripts/release.sh prepare` and `scripts/release.sh publish`; never tag, move `main` or move a tag by hand.
- **Branches:** every repo (the root and each submodule) works on `develop`. `main` holds the latest release and is moved only by `publish`.
