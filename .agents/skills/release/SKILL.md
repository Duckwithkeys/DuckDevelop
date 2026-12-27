---
name: release
description: Use when preparing, versioning, packaging, tagging or publishing a DuckDevelop release, or when a published release turns out to be broken.
---

# Release DuckDevelop

Publish only from an up-to-date, tested `main` commit. Never bundle unfinished features
or last-minute fixes into the release commit.

## 1. Prepare

1. Merge the features and fixes first. The release commit holds only the version,
   changelog, and release documentation updates.
2. Add a `## [X.Y.Z] — YYYY-MM-DD` entry to the top of `CHANGELOG.md`, written for
   photographers. Entries in DuckDevelop run newest to oldest.
3. Update any current-version references in `README.md` and `SettingsWindow.swift` (if
   applicable) so they match `X.Y.Z`.
4. From the repository root, run:

```sh
scripts/build.sh                               # if rust/ or vendor/rawmakase changed
cargo test --manifest-path rust/Cargo.toml
swift test
python3 -B scripts/check_repo.py
```

5. Commit as `release: prepare vX.Y.Z` and get it onto `main`.

## 2. Package and verify

Still on that clean `main` commit (`git status` clean, `sha=$(git rev-parse HEAD)`):

1. Build the release binary and package `DuckDevelop.app` / `DuckDevelop-vX.Y.Z.dmg`.
2. Open the packaged `.app` directly (not just `swift run`) and verify:
   - Launch succeeds and the app icon renders cleanly.
   - Version matches `vX.Y.Z` in Settings → About.
   - The main changes of the release work on a real photo, including saving a
     `.duckdevelop` sidecar and exporting.

## 3. Publish

Ask the person you are working for before publishing. Then:

```sh
gh release create vX.Y.Z DuckDevelop-vX.Y.Z.dmg -R Duckwithkeys/DuckDevelop \
  --target "$sha" --title "DuckDevelop vX.Y.Z" --notes-file <notes.md>
gh api repos/Duckwithkeys/DuckDevelop/releases/latest --jq '.tag_name, .assets[].name'
```

Attach exactly one `.dmg` asset to the release.

## If a release is broken

Fix it and publish a higher version. Do not move a tag or replace a published DMG.
