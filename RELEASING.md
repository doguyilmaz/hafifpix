# Releasing HafifPix

Tapster evaluates pushes to `main` for a new `vMAJOR.MINOR.PATCH` tag.
The tag selects the release workflow and source revision. Retrying a failed
run uses that revision, including its build settings.

The release job builds with the macOS 26 SDK or later and targets macOS 15.
It tests the packaged engines, attests the archive and opens a draft.
Only the Tapster hub should sign, notarize and publish the DMG, sign the
Sparkle feed and update the Homebrew cask.

## Update compatibility

The tag supplies `CFBundleShortVersionString`. The integer `CFBundleVersion`
is 100000 plus the release workflow run number. Sparkle compares this build
number with the installed build, so it must increase across releases.

Keep publication on hold unless the hub preserves the integer build in
`sparkle:version`, includes the app's `sparkle:bundleIdentifier` in the
signed feed and signs with the key trusted by existing installations.
The cask must also link `Contents/Resources/bin/hafif`.
