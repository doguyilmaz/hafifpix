<p align="center">
  <img src="docs/icon.png" width="128" alt="HafifPix">
</p>

<h1 align="center">HafifPix</h1>

<p align="center">
  A native image optimizer for Apple silicon Macs running macOS 15 or later.<br>
  <a href="https://hafifpix.doguyilmaz.com">Website</a> · <a href="https://hafifpix.doguyilmaz.com/tr">Türkçe</a> · <a href="https://github.com/doguyilmaz/hafifpix/releases/latest">Download for Mac</a> · <a href="#install">Homebrew</a>
</p>

<p align="center">
  <img src="docs/demo.gif" width="720" alt="HafifPix optimizing images">
</p>

New installations use **Safe** (lossless, Fast, up to three simultaneous
files). The original keeps its name. A copy of `photo.jpg` becomes
`photo-hafif.jpg`, then `photo-hafif-2.jpg` if that name is taken.
Choose **Overwrite** to replace an original only with a smaller verified
result. Optional sidecar backups use `photo.orig.jpg` and `photo.orig-2.jpg`.
Background removal saves `photo-nobg-hafif.png`. Folder scans skip these suffixes and older `-nobg` files. Select one
directly to process it again.

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/window-dark.png">
    <img src="docs/window.png" width="700" alt="HafifPix results with original and output sizes">
  </picture>
</p>

## Features

- **Formats** include PNG, JPEG, GIF (including animated), SVG and WebP. HEIC and AVIF sources are accepted for conversion to a separate file.
- **Modern engines**, bundled inside the app with no dependencies: oxipng,
  pngquant, MozJPEG, jpegoptim, gifsicle and cwebp
- **Convert** to WebP, PNG, JPEG, HEIC or AVIF (when available). JPEG, HEIC and AVIF require lossy mode. JPEG conversion rejects transparency. Animated GIF can be converted to animated WebP. SVG and same-format inputs are skipped during conversion.
- **Resize on optimize**: fit within a max dimension before compressing
- **Background removal**: extract the subject to a transparent PNG. Flat
  backgrounds get a pixel-exact flood fill; photos use Apple's Vision model
- **Sortable results table**: click any column (state, name, size, savings,
  details); column widths and order persist
- **Undo** restores overwritten files in the current session. The cache is limited to 4 GiB. Externally changed files are protected from stale restores.
- **`hafif` CLI** for scripts and CI with independent settings
- **Finder integration**: Open With, Services menu, dock drops

## Working with files

- **Safe**, **Web** and **Smallest** select lossless, lossy WebP and higher-effort lossy settings. Profiles reset resizing and size targets. Check the active settings before adding files.
- **Save Profile** in the profile menu remembers quality, format, resize and savings settings. Applying a saved profile always selects copies, leaves the destination and job limit in place and turns off moving originals to Trash.
- **File → Review Before Saving** (⇧⌘O) prepares one raster image for a zoomable comparison of dimensions, size, color profile and EXIF/GPS presence. Drag across the image to compare, or try a different profile without changing the queue. Saving reuses the prepared copy. For completed jobs, select a row and press B to compare or Space to preview the result.
- **Output** chooses a destination and can preserve subfolders relative to each dropped folder. Directly selected files go to the destination root. **Save only smaller copies** skips equal or larger results. Set a minimum percentage in Files to require more savings. Background removal always writes a separate PNG.
- **Files** sets a maximum dimension and optional size target in decimal KB. A lossy size search makes at most five attempts. Resizing changes pixels. Resized JPEG uses a single JPEG encode. Unsupported transformations and unmet targets are reported.
- **Pause Queue** (⇧⌘P) lets running jobs finish while queued files wait. Use the same shortcut to resume.
- **Find files** matches original and result names. Clear and rerun act on matching rows. **Export Results** (⇧⌘E) writes the filtered list to CSV with paths, byte counts and status. **Copy Files** in the context menu places successful results on the pasteboard.
- **Cancel** (⌘.) stops pending jobs and requests cancellation of running jobs. Clearing only removes finished rows. A write that has already committed is retained. Filter failures in the toolbar to limit retry and clear actions to the displayed rows.
- **File → Watch Folder** processes new files directly inside the selected folder while the app runs. Subfolders and files already present are ignored. Watching and pasting always produce copies. **Paste Images** (⇧⌘V) accepts file URLs or an image saved first as PNG.
- **Shortcuts** provides *Optimize Image with HafifPix*. It returns a new file with safe settings and converts HEIC and AVIF sources to PNG.
- Copies may be larger than the input. The app distinguishes new bytes written from savings on overwritten files. A metadata preference applies where the destination supports it. Conversion or resizing may lose format-specific information such as HDR or auxiliary images. Keep originals for archival work.

## Privacy

Image processing runs locally. Automatic update checks contact GitHub through
Sparkle. Choose **Manually** to disable scheduled checks. Photos may retain
location data and other metadata. Review the output before sharing it.
CSV reports and CLI JSON can contain full file paths.

## Install

```sh
brew install --cask doguyilmaz/tap/hafifpix
```

Installs the app and puts the `hafif` CLI on your PATH.

Or download the DMG from
[Releases](https://github.com/doguyilmaz/hafifpix/releases) and drag HafifPix
to Applications. To install the CLI, open **Settings → General → Command line tool**.

HafifPix checks for updates every two hours by default, including when installed through
Homebrew. Change the interval or select **Manually** in **Settings → General → Updates**.
Use **HafifPix → Check for Updates…** at any time.

## Settings

<table>
  <tr>
    <td align="center"><img src="docs/settings-general.png" width="150"><br><sub>General</sub></td>
    <td align="center"><img src="docs/settings-quality.png" width="150"><br><sub>Quality</sub></td>
    <td align="center"><img src="docs/settings-speed.png" width="150"><br><sub>Speed</sub></td>
    <td align="center"><img src="docs/settings-files.png" width="150"><br><sub>Files</sub></td>
    <td align="center"><img src="docs/settings-engines.png" width="150"><br><sub>Engines</sub></td>
  </tr>
</table>

## Build

Requires Xcode 26 and Apple Silicon. The first app build downloads pinned Homebrew bottles for macOS 15. To update a bottle, use the formula’s `arm64_sequoia` SHA-256 in `scripts/engines.sha256` and run `make app` to check linking, deployment targets and encoding. Set `HAFIFPIX_TOOLS_DIR` to use an existing directory of compatible engines instead.

```sh
make app          # build dist/HafifPix.app (self-contained)
make run          # build and open
make install      # copy to /Applications
make install-cli  # symlink hafif into a directory on your PATH
make test         # unit tests
```

The bundling script copies the engine binaries and their dylibs into the app
and re-links them, so the built app runs on Macs without Homebrew.

## CLI

```sh
hafif screenshots                       # safe copies
hafif --overwrite --backup sidecar photo.jpg
hafif --profile web --resize 2048 --keep-folders --output exports assets
hafif --only-smaller --output exports screenshots
hafif --min-savings 10 screenshots
hafif --list-presets
hafif --preset "Blog" --output exports photos
hafif --convert jpeg --jpeg-quality 85 photo.heic
hafif --quality 80 --target-kb 250 --convert webp photo.png
hafif --convert png photo.heic
hafif --remove-background item.png
hafif --dry-run --json -- photos
```

Explicit options override `--profile` or `--preset` regardless of order. Use one profile per invocation. By default the CLI ignores saved app preferences. Use `--use-app-settings`
to load them before command-line options. Moving the source to Trash after
a smaller conversion always requires `--trash-source` in the CLI. HEIC and
AVIF inputs are always retained. JPEGs with auxiliary images detected by ImageIO
(such as HDR gain maps) skip same-format optimization. Converting one always
keeps the source because the copy may lose those images. Use `--lossy` or `--quality` to allow lossy
compression. On the default safe profile, format-specific quality flags enable lossy compression only for those output formats. `--lossless` takes precedence. Use `--jobs 0` for automatic parallelism or 1–32 for a manual upper bound. Backups require `--overwrite`. `--dry-run` lists recognized
inputs and effective options without estimating savings.

Exit codes are 0 for successful processing or help, 1 for usage errors or
no recognized images, and 2 for failed, cancelled or explicitly invalid inputs.
JSON results distinguish skipped files from failures.

## Optimization chains

| Format | Chain |
|--------|-------|
| PNG    | pngquant (lossy), then oxipng at levels 1, 2, 4 or 6 (optional Zopfli at Insane) |
| JPEG   | optional jpegli\* (lossy), jpegoptim for quality or metadata, then MozJPEG jpegtran |
| GIF    | gifsicle (per-level optimization, optional lossy) |
| SVG    | built-in minifier (comments, editor metadata, whitespace) |
| WebP   | optional EXIF/XMP removal, then cwebp when enabled (lossless sources stay lossless) |

\* jpegli is used automatically if a `cjpegli` binary is on the system.

## Architecture

```
Sources/
  HafifPixCore/   engine library, no UI
    Models/       formats (magic-byte sniffing), settings, job states
    Engine/       actor job queue, per-format chains, process runner,
                  ImageIO codec, SVG minifier, convert pipeline
    Safety/       atomic replacement, backups, session revert cache
  HafifPixApp/    SwiftUI app (drop zone, live table, settings)
  hafif/          CLI
```

## Website

Run `node site/build.mjs` with Node.js 22 or later to generate the English and
Turkish pages in `dist/site`. Cloudflare Pages serves that directory. The
[CC0 balloon photograph](https://commons.wikimedia.org/wiki/File:Hot_air_balloon_on_blue_sky_(Unsplash).jpg)
is compared with two optional lossy outputs from `hafif --profile smallest`
(JPEG) and `hafif --profile web` (WebP). New installations default to Safe.

## Languages

English, Turkish, German, French, Spanish, Japanese and Simplified Chinese.
To help translate, edit the catalogs in `Localization/*.xcstrings`, run
`make strings` and open a pull request.

## License

GPL v3, see [LICENSE](LICENSE). HafifPix bundles GPL-licensed engines, which
makes GPL the natural license for the distributed bundle. See
[THIRD_PARTY_LICENSES.md](THIRD_PARTY_LICENSES.md) for attributions. Inspired
by [ImageOptim](https://imageoptim.com).
