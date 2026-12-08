---
name: transnap
description: Use when launching or quitting macOS desktop apps, inspecting screens or windows, reading image text with OCR, locating or operating desktop controls, typing text, pressing shortcuts, scrolling, dragging sliders, or drawing circles, curves and multi-stroke shapes on a canvas.
---

# Inspect and operate the macOS desktop

1. Open a requested app with `app(action: "open", app: "TextEdit")`. Supply a bundle ID to disambiguate, or set `background: true` to avoid activating it. Discover running apps, windows, and displays with `app(action: "list")`, `app(action: "windows")`, and `app(action: "displays")`.
2. Inspect the UI with `snapshot(app: "TextEdit")`. To locate a control, pass `role` or `text`; use `root` to limit the search to a known subtree. Refresh stale refs.
3. Use `act(action: "click", ref: …)`, `act(action: "type_text", ref: …, text: …)`, `act(action: "press_key", app: "TextEdit", keys: "cmd+a")`, or `act(action: "scroll", ref: …, direction: "down")`. For a canvas, inspect a display capture and use display coordinates with `act` or `drag`. Confirm the active drawing tool first.
4. Verify the result with a fresh snapshot or capture. When the task calls for closing the app, use `app(action: "quit", app: "TextEdit")`. A five-second timeout can indicate an unsaved-changes dialog. Inspect it before acting.

## Capture and OCR

Use `capture(display_index: 0)` for the display or `capture(window_id: 42)` for a listed window. For OCR, set `output: "text"` or `"both"`. Add `include_positions: true` for text bounds in output-image pixels.

Use `capture(display_index: 0, x: 120, y: 80, width: 240, height: 160, reference_detail: "standard")` for a native-resolution crop. Pixel actions take coordinates of the **whole display image**. To map a point from a returned crop, multiply each axis by the requested crop extent divided by the returned image extent, then add the crop origin. Use the same `reference_detail` for the action. A window capture has its own origin; use a display capture to locate a pixel target.

## Drag or draw

For a slider or straight line, send the endpoints. The drag tool samples the motion automatically.

```json
{"display_index":0,"x":120,"y":180,"to_x":260,"to_y":180,"return_screenshot":true}
```

For shapes, send `path` as the sole geometry argument. Coordinates may be fractional. Uppercase commands use absolute image pixels, lowercase commands use offsets from the current point. Each `M` starts a pen-down stroke and needs a drawing segment. `Z` closes the stroke.

| Shape | SVG path for the drag |
| --- | --- |
| Circle centered at (150,100), radius 40 | `M190 100 A40 40 0 1 0 110 100 A40 40 0 1 0 190 100 Z` |
| Ellipse | `M210 120 A60 30 0 1 0 90 120 A60 30 0 1 0 210 120 Z` |
| Partial rotated arc | `M80 100 A60 35 30 0 1 170 150` |
| Quadratic wave with smooth continuation | `M40 100 Q70 40 100 100 T160 100` |
| Cubic curve with smooth continuation | `M40 100 C60 40 80 40 100 100 S140 160 160 100` |
| Closed polygon | `M60 140 L100 60 L140 140 Z` |
| Two separate strokes, lifting between them | `M60 80 H140 M100 40 V120` |

For any circle centered at `(cx,cy)`, compute `cx+r` and `cx-r` first. Substitute numbers into `M cx+r cy A r r 0 1 0 cx-r cy A r r 0 1 0 cx+r cy Z`. The opposite endpoints define the two semicircles. For an ellipse or partial arc, use `A rx ry rotation largeArc sweep x y`. Rotation is in degrees. Set `largeArc` to 1 for the longer arc and `sweep` to 1 for clockwise travel in screen coordinates.

```json
{"display_index":0,"reference_detail":"standard","path":"M190 100 A40 40 0 1 0 110 100 A40 40 0 1 0 190 100 Z","step_px":3,"step_delay_ms":5,"return_screenshot":true}
```

Start with the defaults of 5 pixels and 3 ms between points. Reduce `step_px` toward 2 for tight curves, or increase it toward 50 for long strokes. Increase `step_delay_ms` toward 50 for apps that need slower pointer input. Each request accepts up to 64 strokes and 2000 sampled points. If it exceeds a limit, use wider spacing or split at stroke boundaries. Set `return_screenshot` to true to check the result.
