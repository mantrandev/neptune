# Neptune

Screenshot and annotation app for macOS. It lives in the menu bar.

## What it does

- Capture the screen, an area, a window, or after a 3 second delay.
- Scrolling capture, down or up.
- Recognize text and QR codes from the screen.
- Annotate with arrows, lines, shapes, text, pen, highlighter, counter, measure, magnifier, spotlight, pixelate and backdrop.
- Copy, save or pin the result on top.
- Change the global shortcuts in Settings.

## Keys

| Keys | Action |
| --- | --- |
| ⇧ ⌘ 1 | Capture screen |
| ⇧ ⌘ 2 | Capture area |
| ⌃ ⌥ ⌘ O | Recognize text or QR |

## Build

Needs macOS 14 or newer and the Swift toolchain.

```bash
./build.sh
open build/Neptune.app
```

macOS asks for Screen Recording permission. Scrolling capture also needs Accessibility.
