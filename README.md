# Editor Viewport Bookmark

A docked editor plugin for **Godot 4.7** (non-mono build, GDScript only) that saves named camera points inside a scene — each point stores the position and rotation of an editor viewport camera (or the global canvas transform for the 2D view) plus a free-text note explaining why it exists, e.g. *"hero shot framing"* or *"lighting check angle"*.

It is an editor tool only — it never touches gameplay code, and it never writes to your `.tscn` file. Points are stored per scene in a dedicated, git-ignored folder.

![Editor Viewport Bookmark — plugin panel showing the 2D View target with a saved point](Screenshot1.png)

## Features

- **Docked panel** — a custom `EditorDock` (left-upper default slot, vertical/floating layouts) with collapsible sections so the points list can expand to fill the panel.
- **Viewport selector** — `3D Viewport 0` … `3D Viewport 3` and `2D View`. Everything below the selector operates on the chosen target.
- **Capture** — enter a name and an optional note, then "Capture current camera". For 3D slots this stores position + rotation; for the 2D view it stores origin + rotation + uniform scale.
- **Shared 3D list** — all four 3D slots share one list; any saved 3D point can be applied to whichever 3D viewport is selected. The 2D view keeps its own list.
- **Apply** — one-click jump of the selected viewport back to a saved transform. If the target has no active camera or the Camera Override system is active, Apply fails with a clear reason instead of silently doing nothing.
- **Return to zero** — resets the selected viewport to its default state (position/rotation zeroed for 3D; origin (0,0) / rotation 0 / scale-zoom 1.0 for 2D). Hardcoded all-defaults record — it never touches saved points or JSON.
- **Scene-type auto-switch** — opening a 2D scene selects "2D View"; opening a 3D scene while the 2D view is selected switches to "3D Viewport 0".
- **Edit** — select a point and edit its name/note inline, then "Save changes". Only name/note are mutable; transforms and provenance are preserved.
- **Update location** — re-captures the current target viewport's transform into the selected point, keeping name/note unchanged.
- **Delete** — button arms to "Confirm delete?"; any selection change or refresh disarms it.
- **Reorder** — per-row ▲/▼ buttons move points within their `view_type` group (3D slots share one list; 2D keeps its own).
- **Colour-coded rows** — each row has a colour swatch; the chosen colour becomes the row background with luminance-aware text, plus a clear button to remove the colour.
- **Per-scene persistence** — one JSON file per scene under `res://EVB-points/`, named by a sanitized version of the scene's `res://` path. Switching scenes refreshes the list automatically via the plugin's `scene_changed` hook.
- **Defensive handling** — missing/corrupt JSON, wrong schema, invalid records, and scene-path mismatches are handled with clear warnings rather than crashes.

## How it works

| Target | Stored state | Restored via |
|---|---|---|
| 3D Viewports 0–3 | camera position + rotation (degrees) | `Viewport.get_camera_3d()` |
| 2D View | origin + rotation + uniform scale | `Viewport.global_canvas_transform` |

The 2D view has no camera in Godot's editor, so its "camera" state is the global canvas transform. Non-uniform 2D canvas scales are rejected at capture time.

## Installation

1. Copy the `addons/Editor-Viewport-Bookmark/` folder into your project's `addons/` folder.
2. Enable it via **Project Settings → Plugins** — the "Editor Viewport Bookmark" dock appears in the editor.

## Usage

1. **Pick a viewport** from the dropdown: `3D Viewport 0` … `3D Viewport 3` or `2D View`. The list below operates on that target; for 3D slots the list is shared across all four, while the 2D view keeps its own single-view list.
2. **Capture** — enter a name and an optional note, then click "Capture current camera".
3. **Apply** — click "Apply to this viewport" to restore that point's transform on the selected viewport.
4. **Edit** — select a point and edit its name/note inline, then click "Save changes".
5. **Update location** — click "Update location" to re-capture the current viewport transform into the selected point (name/note kept).
6. **Reorder / colour-code** — use the ▲/▼ buttons and the colour swatch on each row.
7. **Delete** — click "Delete" (it arms to "Confirm delete?"), then click again to confirm.
8. **Return to zero** — click "Return to zero" to reset the selected viewport to its default state.

## Storage & git exclusion

All plugin data lives in `res://EVB-points/` (one JSON file per scene) and can be excluded from version control via the `.gitignore` entry `/EVB-points`. 

Schema (v1): `{ "version": 1, "scene_path": "res://...", "points": [ ... ] }`. 3D records store `position` + `rotation_deg`; 2D records store a `transform_2d` object (`origin`, `rotation_deg`, `scale`).

## Known limitations

- **Scene renamed/moved** — points are keyed by scene `res://` path; if a scene is renamed/moved, the stored file may no longer match. The panel warns on load but still shows the points.
- **No undo/redo integration** for jumps; no multi-scene batch operations; no import/export between scenes (possible later).

## License

MIT — see [LICENSE](LICENSE). Copyright (c) 2026 Douglas Austin.

Created using LM Studio, on personal laptop running **Inkling 2 Mini** https://lmstudio.ai/models/thinkingmachines/inkling-2-mini