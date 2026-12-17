# 7-Zip console component

- Upstream: https://www.7-zip.org/ and https://github.com/ip7z/7zip
- Version: 26.03, published 2026-09-03.
- Source: https://github.com/ip7z/7zip/releases/download/26.03/7z2603-src.tar.xz
- Original macOS distribution (license / manual): https://github.com/ip7z/7zip/releases/download/26.03/7z2603-mac.tar.xz
- Each iTools package includes only its own 7zz executable, compiled from the unmodified source for macOS 12.0 or later. The repository stores separate builds in `Vendor/7zip/arm64/7zz` for Apple silicon and `Vendor/7zip/x86_64/7zz` for Intel.
- To rebuild from the repository root, run `ARCH=arm64 ./scripts/build-7zip.sh` or `ARCH=x86_64 ./scripts/build-7zip.sh`. Each build verifies the source archive and writes only the requested executable. `shasum -a 256 -c Vendor/7zip/SHA256SUMS.txt` checks the archive and both committed executables.
- The complete corresponding source is included in 7z2603-src.tar.xz. Upstream's LGPL and additional unRAR / BSD notices apply to this separately executed component, not iTools's own MIT source.
- See License.txt and COPYING.LGPL.txt. No proprietary FastZip or iRightMouse files are redistributed.
- iTools invokes this executable through Process, without a shell. Passwords are sent through stdin, never command arguments. AES ZIP requires a compatible extractor.
