# dvScanner

Native macOS disk space analyzer written in Swift & SwiftUI with zero third-party dependencies.

## Features

- **Fast APFS scanning:** uses Darwin `getattrlistbulk(2)` for both directory traversal and opaque bundle measurement, plus a 5-worker pool for parallel opaque directory sizing.
- **Smart categorization:** YAML-driven rules ([classifier.yml](dvScanner/Resources/classifier.yml)) with hierarchical subcategories (`Development / Apple`, `Development / Android`, `Development / JetBrains`, `Development / Node.js`, `Development / Python`, `Development / PHP`, `Development / Rust`, `System / macOS`, `System / Spotlight`, `Cloud Disks`, `Projects`, `User Data`, etc.).
- **Safe mount & firmlink handling:** excludes virtual/loopback filesystems (`devicefs`, `nullfs`, `autofs`, `devfs`) and mounted disk images (`hdiutil info`), deduplicates hardlinks, and skips cloud placeholders.
- **SQLite scan cache:** stores the latest scan per root in `~/Library/Caches/dvScanner/cache.db` with automatic invalidation on mount or rule changes.
- **macOS native UI:** sidebar with category/subcategory totals, breadcrumb directory browser, Reveal in Finder, targeted directory rescan, and JSON summary export.

## Requirements

- macOS 14.0 (Sonoma) or later (Universal: Apple Silicon & Intel)
- **Full Disk Access** (System Settings → Privacy & Security → Full Disk Access) recommended for scanning protected directories such as `~/Library/Mail`, `~/Library/Safari`, and system folders.

## Installation

Download the signed and notarized `.dmg` or `.zip` from [GitHub Releases](https://github.com/druidvav/dv-scanner/releases), then drag `dvScanner.app` to `/Applications`.

## Building from Source

```bash
xcodebuild -project dvScanner.xcodeproj -scheme dvScanner -configuration Release build
```

Run unit tests:

```bash
xcodebuild -project dvScanner.xcodeproj -scheme dvScanner -destination 'platform=macOS' test
```

## Custom Classification Rules

You can override the bundled rules by placing a custom YAML file at:

```text
~/Library/Application Support/dvScanner/classifier.yml
```
