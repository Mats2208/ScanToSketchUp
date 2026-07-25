# Third-Party Notices

ScanToSketchUp bundles the third-party material listed below, which remains under
its own license. Repository licensing is described in [`LICENSES.md`](LICENSES.md).

The application code itself has **no third-party software dependencies**: the iOS
app uses only Apple system frameworks, and the SketchUp extension bundles no gems
(its `.rbz` writer and ZIP reader are pure Ruby written for this project).

---

## Inter (typeface)

- **Files:** `ios-scanner/Resources/Fonts/Inter-Regular.ttf`, `Inter-Medium.ttf`,
  `Inter-SemiBold.ttf`, `Inter-Bold.ttf`, `Inter-ExtraBold.ttf`
- **Copyright:** Copyright (c) 2016-present, The Inter Project Authors
- **Project:** https://github.com/rsms/inter
- **License:** SIL Open Font License 1.1 — full text in
  [`ios-scanner/Resources/Fonts/OFL.txt`](ios-scanner/Resources/Fonts/OFL.txt)

The fonts are embedded unmodified and are not sold separately. "Inter" is a
trademark of Rasmus Andersson; this project is not affiliated with or endorsed by
the Inter project.

---

## Generated background images

- **Files:** `marketing-assets/generated/bg-portrait-01.png`,
  `marketing-assets/generated/bg-landscape-01.png`
- **Origin:** produced with an image model (`gpt-image`); the exact prompts are
  recorded in `marketing-assets/generation-manifest.json`.
- **Scope:** these two files are *only* the atmospheric backgrounds. All text,
  logos, UI composition and layout in the marketing assets are generated
  programmatically by `marketing-assets/build.py` and `branding.py` (Pillow) and
  are original to this project.
- **Note:** the copyright status of purely model-generated imagery is unsettled in
  several jurisdictions. If you need guaranteed rights for your own distribution,
  regenerate or replace them — the manifest and build scripts make that a
  one-command operation.

---

## Trademarks

SketchUp is a trademark of Trimble Inc. Apple, iPhone, iPad, ARKit, RoomPlan and
App Store are trademarks of Apple Inc. Supabase is a trademark of Supabase Inc.
This project is not affiliated with, endorsed by, or sponsored by any of them.

The name "ScanToSketchUp" and the project's logos and branding are not covered by
the Apache-2.0 grant (see section 6 of the license); see `LICENSES.md`.
