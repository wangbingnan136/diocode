---
name: diocode-theme
description: Makes a DioCode (BaoCode) color theme, with or without a background image, as a .vsix. Use when the user wants DioCode's look changed: a theme from a picture or wallpaper (图片转主题, 用这张图当背景), one from a described mood or palette (定制配色, 换个风格), or an earlier one redone with another accent, tint or mode.
---

# DioCode theme

`make_theme.dart` (beside this file) recolors Bao Dark, Bao Light or both to an image or to the colors given, puts the image under the agents' window, and checks WCAG AA. You settle the brief with the user, run it, and hand over a `.vsix`. **The user switches themes themselves**: `settings.json` stays as it is.

## Steps

1. **Settle the brief**: name, mode (dark, light, both), accent, and wallpaper (theirs, a generated one, none). Take what the user already said, and ask for the rest in one round. For a mood in words, offer two or three palettes, each an accent and a grey as `#RRGGBB` with a phrase on its feel. Told to just do it, choose and say what you chose. Done when all four are settled.

2. **Get the image** (skip for colors alone).
   - Theirs: Read it. Name its _signature color_, the one a person would remember it by (a red scarf, blood on a face): often a small area, not the sky or wall that fills it.
   - Generated: `mcp__baocode__generate_image`, `aspect_ratio` 16:9, asking for a calm picture without text, its left quarter plain and as dark (or light) as the mode: the side bar lies there. Done when the user likes the picture.

3. **Run** from the repository root, one run at a time:

   ```sh
   dart .claude/skills/diocode-theme/make_theme.dart [image] --name "<name>" --mode <mode> --out "$HOME/Downloads"
   ```

   - `--accent '#RRGGBB'`: needed without an image; with one, picked from it.
   - `--neutral '#RRGGBB'`: the tinge of the greys (backgrounds, borders, text). The more vivid it is, the stronger, and strongest to the eye in light. Without it, a hint of the image's main color or the accent.
   - `--set 'editor.background=#000000,sideBar.background=#0A0A0A'`: VS Code color ids given outright, one mode only. Every other color keeps Bao's lightness, so pure black, or a button of exactly the brand's color, needs this.
   - `--tint 0..1`: how much of the side bar's color covers the image. Left out, it is the least that keeps text legible.

4. **Check the report.** Done when both hold:
   - "Accent used" is the signature color. If not, run again with `--accent`: the closest candidate listed, else a color sampled from that area's pixels (a tiny one never reaches the candidates).
   - The exit code is 0. With 2, a line marked `LOW` names text under AA: change `--set` or raise `--tint`. When the user prefers it anyway, tell them which text suffers.

   A tint of 0.8 or more all but hides the image: say so, and offer the other mode or a calmer picture. A dark picture in a light theme always ends there, so for `both` suggest a single-mode theme for each, with a picture of its own.

5. **Hand over**, in the user's language, with the `.vsix` as a link (`open -R` shows it in Finder):
   - **Turn on**: drag the `.vsix` onto the **IDE** window (the agents' window does not take it) and confirm Install, or 扩展 → 从 VSIX 安装…. Then choose it in 设置 → 外观 → 颜色主题. No restart.
   - **`both`**: choose 自动 there, and the two themes as 日间首选主题 and 夜间首选主题.
   - **Go back**: choose the former theme there (read its name from `workbench.colorTheme`), or Bao Dark / Bao Light.
   - **Remove**: switch away first, then uninstall it under 扩展.

   Done when the user knows how to turn it on and how to go back to the theme they have now.

6. **Adjust** from what they say or from a screenshot, which you Read: steps 3–5 again under the same name.

## Reference

- **The name is the theme's identity.** The same name replaces the earlier theme, at once if it is in use. So a variant to compare gets a new name, and a built-in theme's name is never shown. A `both` theme adds " Dark" and " Light" and is installed beside a single one of its name.
- **AA here** is 4.5:1 over at least 95% of the image, and over 95% of its left quarter; bright specks may fall short. Placeholders and disabled text are exempt, as in WCAG.
- **The image costs next to nothing**: a still JPEG of at most 2560 px (26 MB decoded at worst). Measured redrawing at 60 fps on a Mac: +0.3 points of CPU, +0.1 ms a frame. Colors alone cost nothing.
- **What needs a change to the app, not this skill**: a different image for home and chat, an image behind the IDE, animation, frosted glass. The last two keep the window redrawing or blurring; advise against them.
- **Formats**: PNG, JPEG, WebP, GIF, BMP, TIFF (an animated one gives its first frame). On macOS HEIC first becomes PNG with `sips -s format png in.heic --out /tmp/in.png`, SVG with `qlmanage -t -s 2560 -o /tmp in.svg`, which pads it to a square with white: cut that off with `sips -c <height> <width> /tmp/in.svg.png`.
- **A grey image** has no vivid candidate: choose the accent with the user.
- **With a restart instead of dragging** (only when the user asks for it): add `--install "<data folder>"`: `$BAOCODE_DATA_DIR`, else `dataDir` in `~/.diocode/config-dir.json`, else `~/Library/Application Support/diocode` (macOS), `%APPDATA%\diocode` (Windows), `~/.config/diocode` (Linux). Only a passing theme is installed; exit 2 leaves the `.vsix` for manual review. Ask the user to restart DioCode before choosing it.
