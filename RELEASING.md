# Releasing HafifPix

## GitHub Actions

1. Add a `## MAJOR.MINOR.PATCH` section to CHANGELOG.md and run `make app`.
   Run `HAFIFPIX_TOOLS_DIR="$PWD/dist/HafifPix.app/Contents/Resources/bin" swift test --build-system native -c release`.
2. Run `gh workflow run preflight.yml` and check the result. The release uses
   `MACOS_CERT_P12` (base64), `MACOS_CERT_PASSWORD`, `MACOS_SIGN_IDENTITY`,
   `APPLE_ID`, `APPLE_TEAM_ID`, `NOTARY_PASSWORD`, and `SPARKLE_PRIVATE_KEY`.
   Configure these as Actions secrets. Keep the Sparkle signing key backed
   up securely so existing installations can verify updates.
3. Tag the reviewed commit with `git tag "v$VERSION" "$COMMIT"` and push only
   that tag with `git push origin "refs/tags/v$VERSION"`.
4. The release workflow sets the marketing version from the tag and the
   integer build number from the workflow run. It tests the signed package,
   notarizes and staples the disk image, verifies the signed Sparkle feed,
   and publishes both assets. Check the release notes and download links.

## Homebrew

Set `HOMEBREW_TAP_GITHUB_TOKEN` with contents write access to the tap for
automatic updates. If that step is skipped, use an authorized GitHub CLI
session to run `make tap V="$VERSION"`. The cask checksum must match the
published, stapled DMG.

## Manual fallback

Set the marketing version in Resources/Info.plist and choose an integer
build number higher than the last published build. Configure a Developer ID
Application signing identity and a notarytool keychain profile locally.

```sh
SIGN_IDENTITY="$MACOS_SIGN_IDENTITY" make dmg
image="dist/HafifPix-$VERSION.dmg"
xcrun notarytool submit "$image" --keychain-profile "$NOTARY_PROFILE" --wait
xcrun stapler staple "$image"
xcrun stapler validate "$image"
make appcast
```

Publish the stapled image and the signed appcast.xml from dist/release
together under the matching version tag. Changes to either file invalidate
its signature. Keep the matching source and third-party license notices
available with each public release.
