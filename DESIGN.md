# DESIGN.md - Fastlane Handbook

## Design Philosophy: Flight Control / High-Density Terminal

### Modes
- Primary: **Read** (comprehension, code legibility, parameter scanning).
- Secondary: **Operate** (copying commands, searching action flags, configuring CI environment variables).

### Palette & Tokens
- **Canvas / Background**:
  - Dark: `#0D1117` (Deep aerospace carbon)
  - Dark Elevated Surface: `#161B22` (Card / sidebar / panel)
  - Dark Border: `#30363D` / `#21262D`
  - Light Canvas: `#F6F8FA`
  - Light Surface: `#FFFFFF`
  - Light Border: `#D0D7DE` / `#E1E4E8`
- **Brand Accents**:
  - Rocket Crimson: `#E11D48` (Primary brand accent, interactive elements)
  - Crimson Hover / Light Text: `#BE123C` (Light mode text `5.9:1+`) / `#FB7185` (Dark mode text `7.0:1+`)
  - Flight Amber: `#F59E0B` (Warning, deprecated tags, status indicators)
  - Emerald Green: `#047857` (light) / `#34D399` (dark) (Success, stable channel, return types)
  - **Proxy constraint:** Keep `base: '/oss/fastlane-handbook'` in `astro.config.mjs` for Vercel rewrite compatibility.

### Typography
- **Prose & Headings**: System sans (`ui-sans-serif, system-ui, -apple-system, BlinkMacSystemFont, "Segoe UI", Roboto, "Helvetica Neue", Arial, sans-serif`).
- **Code & Monospace**: High-legibility developer monospace (`ui-monospace, "SF Mono", "JetBrains Mono", Menlo, Consolas, "Liberation Mono", monospace`).
- High-contrast rules: Contrast ratio minimum 7:1 for body copy against canvas.

### Anti-AI Slop Rules
1. **No nested cards within cards**: Use clean dividers, borders, and typographic rhythm rather than nesting rounded boxes inside rounded boxes.
2. **No purple-to-blue linear gradients**: Use deliberate, purposeful single-hue brand accents (`#E11D48`).
3. **No generic pill-shaped floating buttons with blurry drop shadows**: Buttons are structured, compact, with clean border radius (`4px` to `6px`).
4. **No throat-clearing prose**: Never start guides with "In this tutorial we will dive into...". Open directly with the problem statement, configuration snippet, or architectural diagram.
5. **Table-first parameter reference**: Fastlane action options must be presented in compact, sortable, scannable tables showing Key, Env Var, Type, Default, and Required status.
