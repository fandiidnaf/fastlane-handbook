# Fresh-Context Review Checklist (`fastlane-handbook`)

Review the current git diff (`git diff main...HEAD` or staged diff) in a **fresh, read-only context** without relying on the author's reasoning history.

1. **Correctness & Site Policy:**
   - `astro.config.mjs` keeps `base: '/oss/fastlane-handbook'` and the `fandiidnaf.github.io` redirect intact.
   - `public/google0f28e4ba386520d1.html`, `public/robots.txt`, and `public/favicon.svg` remain present.
   - JSON data under `src/data/` matches the schemas expected by `VersionBadgeStrip.astro` and action docs.
2. **UI / UX & Contrast (`DESIGN.md` + `ui-pipeline`):**
   - Both **Light Mode** and **Dark Mode** maintain readable contrast (`>= 4.5:1` body, no hardcoded white text on light surfaces).
   - No emoji icons in navigation, no purple-blue gradients, no colored halo glows, no nested card soup.
   - Mobile (`360px` / `390px`), tablet (`768px`), and desktop (`1440px`) render cleanly without horizontal page overflow.
3. **Loop Integrity & Security:**
   - No hardcoded secrets, no newly added lint/type suppressions, and no weakened verification hooks.
   - Keep `scripts/loop/verify.sh fast` read-only and under 20s.

Return concrete file:line findings grouped by severity (`BLOCK`, `WARN`, `NIT`).
