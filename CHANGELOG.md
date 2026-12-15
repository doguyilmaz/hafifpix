# Changelog

## 2.0.3

- Rotate the signing key used to verify future updates. Install this version to keep receiving automatic updates without delay.

## 2.0.2

- Keep the comparison divider in view while zooming and panning. Open comparisons and error details directly from the results list.
- Fit all five columns in narrow windows and improve contrast for selected rows.
- Clear an empty search or search all files without losing the query when the error filter is on.
- Align the profile and output controls, size Settings to each tab, and keep keyboard focus off controls until navigation begins.
- Warn when overwriting without a backup and prevent file dialogs from stacking.
- Apply queue pauses before newly scanned images can start.

## 2.0.0

### Upgrading from 1.x

- New installations save lossless copies by default. Check your output mode after upgrading. Existing backup preferences can keep overwrite mode enabled.
- The CLI now saves a separate copy and uses independent settings by default. Scripts that replace originals must pass `--overwrite`. Use `--backup sidecar` or `--backup trash` with that option to keep a backup.
- Use `--lossy` or a quality option for lossy compression. Set `--jobs 0` for automatic concurrency or choose 1 to 32 workers.
- Requires macOS 15 or later on Apple silicon.

### Changes

- Review a zoomable comparison before saving, reuse profiles, and choose an output folder with optional subfolder preservation.
- Pause or resume a batch, find files, filter failures, and export filtered results to CSV.
- Watch a folder for new images, paste images, or optimize a file from Shortcuts.
- Set size and savings targets, convert to JPEG or PNG, and use `--dry-run` or `--json` in scripts.
- Protect originals when a file changes during processing or a JPEG contains an HDR gain map detected by ImageIO.
- Verify the signed update feed against the application identifier and reject installer packages.
- Use Liquid Glass controls on macOS 26 and later. Automatic update checks default to every two hours and can be turned off.

## 1.3.1

- New app icon rebuilt with Icon Composer for a crisp Liquid Glass look
- More secure command line tool installation
- Reliability: the toolbar can no longer get stuck after removing files
  mid-optimization; file pickers no longer block the window
- Refreshed README with a demo and screenshots

## 1.3.0 (2026-07-11)

- Install the `hafif` command line tool from Settings, General (no more manual symlink)
- `hafif --version` now reports the real app version

## 1.2.2 (2026-07-11)

- Fixed a crash on launch: the localization resource bundle was not found
  when the app ran outside its build directory (affected 1.2.0 and 1.2.1)
- App and CLI now share settings correctly (settings suite no longer equals
  the bundle identifier)

## 1.2.1 (2026-07-11)

- Language picker now shows System Default instead of blank when no override is set
- Relaunch button sits on the language row (no layout shift)
- Removed em-dash from Sparkle's English update message

## 1.2.0 (2026-07-11)

- Localized into Turkish, German, French, Spanish, Japanese and Simplified
  Chinese (string catalogs under `Localization/`, contributions welcome)
- In-app language picker in Settings, General (or use the macOS per-app
  language setting)

## 1.1.1 (2026-07-11)

- Background removal reworked as a hybrid: flat backgrounds (logos, screenshots,
  graphics) use a pixel-exact flood fill with color decontamination and speck
  cleanup; photographic subjects keep using Apple's Vision model
- Fixed white fringe on extracted edges

## 1.1.0 (2026-07-11)

- Background removal (right-click): subject extraction to a transparent sibling
  PNG, automatically optimized afterwards
- Click-to-sort on all table columns (state, name, original size, savings
  percentage, status)
- Status bar shows resolution and a clickable reveal-in-Finder path for the
  selected file; count and total size for multi-selection
- Settings hint only shows for an empty list; a finished list without savings
  reports "Already optimized"
- Releases are built on the macos-26 runner so the app links against the
  macOS 26 SDK (restores the current system appearance)

## 1.0.1 (2026-07-11)

- New app icon from designed artwork (photo frame and feather)
- Table columns fit the default window: no premature horizontal scrollbar
- Column widths and order persist across launches

## 1.0.0 (2026-07-11)

- First release: in-place optimization for PNG, JPEG, GIF, SVG and WebP with
  bundled engines (oxipng, pngquant, MozJPEG, jpegoptim, gifsicle, libwebp)
- Lossy and lossless modes, quality sliders, four optimization levels
- Convert to WebP, HEIC and AVIF; resize on optimize; Trash and sidecar backups
  with session-wide revert
- `hafif` CLI, Finder Services entry, drag and drop, Sparkle auto-updates
