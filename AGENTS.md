# AGENTS.md — Repository Operating Contract

This repository powers **`fastlane-handbook`**, the independent community documentation site for Fastlane built with **Astro 5 + Starlight** and deployed to **`https://fandiidnaf.dev/oss/fastlane-handbook/`**.

Read `PRODUCT.md` and `DESIGN.md` before changing layouts, theme tokens, or site structure.

## 1. Verification (Enforced by Loop Engineering)

Deterministic checks (secret scanning, anti-suppression, site-base policy, shell/Ruby syntax, `src/data/*.json` validation, `tsc --noEmit`, `astro build`, and `dist/` smoke checks) live in `scripts/loop/verify.sh` (`fast` | `commit` | `full` | `status`), wired into `.githooks/`, CI (`deploy.yml`, `upstream-sync.yml`), and AI Stop hooks.

- Run `bash scripts/loop/verify.sh fast` before reporting completion.
- Use `scripts/loop/review-prompt.md` for fresh-context review when a reminder is emitted.
- Never bundle secret overrides with lint/test overrides; override flags are strictly separated (`LOOP_ALLOW_SUPPRESS=1`, `LOOP_ALLOW_TEST_REMOVAL=1`, `LOOP_ALLOW_SECRET_FP=1`).

## 2. Site & Proxy Rules

1. **Preserve base path & redirect:** Keep `base: '/oss/fastlane-handbook'` and the `fandiidnaf.github.io` redirect inside `astro.config.mjs` so Vercel's rewrite works without breaking assets.
2. **Preserve compliance files:** Never delete `public/google0f28e4ba386520d1.html`, `public/robots.txt`, or `public/favicon.svg`.
3. **UI Craft (`DESIGN.md` + `ui-pipeline`):** Support **both** Light and Dark modes cleanly (zero hardcoded white text on light surfaces), keep buttons crisp (`4px–6px` radius, no colored halo glows), avoid emoji icons in navigation, and verify `360px`, `390px`, `768px`, and `1440px` layouts on UI changes.
4. **Upstream sync:** Do not hand-edit generated action docs under `src/content/docs/actions/` or `src/content/docs/deprecated-actions/`; run `bun run sync:actions` instead.
