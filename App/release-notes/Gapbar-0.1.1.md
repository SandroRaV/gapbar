Branding, update ergonomics, and a feed fix.

- Fixed: Sparkle's feed URL. The 0.1.0 bundle carried a placeholder
  hostname (`gapbar.ravana.me`) that never resolved, so update checks on
  0.1.0 could not reach the appcast. 0.1.1 points at the real feed
  (GitHub mirror `appcast.xml`); the URL is baked into the bundle, so
  0.1.0 installs cannot self-update — upgrade to 0.1.1 once (brew or
  direct download) and all later updates arrive automatically.
- Automatic update checks are now on (they were intentionally off while
  no signed release existed).
- New app icon: slate gradient squircle with two menu bar items and an
  amber spacing arrow — generated from code (`tools/make-brand-assets.swift`).
- New menu bar glyph: monochrome template image (macOS tints it for light
  and dark menu bars), replacing the plain SF Symbol fallback.
- Settings window gains a "Check for Updates…" button next to Apply, so
  updates are one click away from the sliders.