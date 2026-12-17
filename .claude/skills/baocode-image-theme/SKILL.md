---
name: baocode-image-theme
description: Turns an image into a BaoCode theme: the image as the window's background, and every color matched to it. Use when the user wants a theme, background or 配色 from a picture or wallpaper (图片转主题, 按这张图做主题, 用这张图当背景), or wants to redo one with another accent, tint, or in dark or light.
---

# Image → BaoCode theme

`image_theme.dart` (beside this file) makes one extension theme holding both halves:

- **Background**: the image, under the agents' window. The side bar's color covers it at `tint`, the conversations at half of what that leaves (`bao.background` in the theme file, read by `lib/theme/theme_background.dart`).
- **Colors**: Bao Dark or Bao Light recolored to the image. The greys take a hint of its main color, Bao's amber accent becomes its accent, and red/green/yellow meanings and syntax are harmonized toward it. Every color keeps its tone, so text contrast stays Bao's.

## Steps

1. **Look at the image** (Read it). Name its _signature color_: the one a person would remember it by (a red scarf, blood on a face), often a small area, not the sky or wall that fills it. Note how dark and how busy it is. Done when you can say the signature color in words.
2. **Find the data folder** of the BaoCode the user runs: `$BAOCODE_DATA_DIR`, else `dataDir` in `~/.baocode/config-dir.json`, else `~/Library/Application Support/baocode` (macOS), `%APPDATA%\baocode` (Windows), `~/.config/baocode` (Linux).
3. **Run** from the repository root:

   ```sh
   dart run .claude/skills/baocode-image-theme/image_theme.dart <image> --name "<name>" --tint <t> --install "<data folder>"
   ```

   - `--name`: the user's, else a short evocative one from the image (Chinese is fine).
   - `--tint`: 0.6 by default. A dark or calm image takes less (0.35) so it shows; a bright or busy one more (0.7–0.8) so text stays readable.
   - `--mode dark|light`: only when the user asked; auto follows the image's brightness.
4. **Check the accent** in the report: if "Accent used" is not your signature color, run again with `--accent '#RRGGBB'`: the closest of "Accent candidates", else the color sampled from the image's pixels (decode it with `package:image` and average the matching pixels of that area; a tiny signature color never reaches the candidates). Done when the accent is the signature color and the exit code is 0 (2 with a `LOW` line means some text fell under 4.5:1: tell the user which pair).
5. **Restart, then switch**: the user quits BaoCode (⌘Q) and opens it again; the running app reads its extensions only at start. Then set `"workbench.colorTheme": "<name>"` in `<data folder>/User/settings.json`, and `"window.autoDetectColorScheme": false` where it is true (Auto shows the system's light or dark theme and ignores `colorTheme`). Done when BaoCode's `logs/events.log` has `[theme] <name>`.
6. **Look**: screenshot the window and Read it. The image should show through the side bar and, fainter, through the conversation. Too faint or too loud: step 3 again with another `--tint`, then step 5's restart.

## Reference

- **Switch only after the restart.** A running BaoCode that has not read the theme yet takes a `colorTheme` naming it as gone: it falls back to the default and writes that over the setting.
- **Without a restart**: drop the `.vsix` (the report's `VSIX:`) on BaoCode's IDE window, or Extensions → Install from VSIX…; that installs and applies at once.
- **Same name, same theme**: each run is a new version of one extension, replacing the old.
- **Needs this repo's BaoCode**: the background exists from the build with `lib/theme/theme_background.dart`; an older BaoCode shows the colors alone. Only the agents' window shows the image; the IDE stays opaque.
- **Trying a dev build**: `flutter build macos --debug`, then `open -n --env BAOCODE_DATA_DIR="$HOME/Library/Application Support/baocode-dev" build/macos/Build/Products/Debug/BaoCode.app`, installing with `--install` into that folder. On macOS its first start may raise a "BaoCode wants to access Documents" prompt that blocks every file access under `~/Documents` (yours included: Interrupted system call) until the user answers it.
- **Formats**: what `package:image` decodes (PNG, JPEG, WebP, GIF, BMP, TIFF); the theme keeps a JPEG of at most 2560 px. HEIC first becomes PNG: `sips -s format png in.heic --out /tmp/in.png`.
- **A grey image** has no vivid candidate: the accent is then its main color, or Material's fallback blue `#4285F4`. Pick one with the user.
