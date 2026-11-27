# Decisions (proposed defaults — confirm on device)

| Area | Decision | Why / status |
|---|---|---|
| Navigation | Custom router (`AppModel.route` + back stack) instead of NavigationStack | One `BrowCamera` is mounted once at the root and never re-parented; camera screens draw over it. |
| Camera lifetime | Camera runs only on camera routes; stopped in background; app-switcher cover | Privacy; engine also stops on background. A new lock always invalidates the previous registration. |
| Exports | Unmirrored ("as others see you") with anatomical Left/Right labels beside each brow | Live preview is mirrored by the engine; exports apply no mirror, so mirroring happens exactly once per surface. |
| Score | `score-0.1-proposed`: ranges 6/4/10/10/3 mm, noise 0.8/0.6/1.5/1.5/0.5 mm, ≥3 reliable features, displayed to 0.5 mm | Placeholder until annotated repeat scans exist. Stored with every scan record. |
| Confidence | min over sides of `1 − residual/6 px`; < 0.25 returns to scan | Uses engine residuals; tune with device data. |
| Face shape | Vision face contour on the frozen still; forehead estimated (brow→chin × 1.5); “Not sure” allowed | Approximate; hairline usually not visible. |
| Presets | Engine curves + `PresetTable` slider offsets (`presets-0.1-proposed`); Natural free | Bold widens slightly; tune on real faces. |
| Quiz | 8 questions: method, goal, over-plucked history, style, tools, experience, visit frequency, spend | Brief pages 3–10 were not in the handoff; wording inferred from the plan. |
| Removal suppression | grow-out goal OR over-plucked OR makeup-only ⇒ no removal steps, no Stray Finder | Unit-tested. Settings goal change applies immediately. |
| Savings copy | Only EUR, only from band lower bound, only if it covers a year in < 12 months; “about N months” | Never invents a precise amount. |
| Primary buttons | Filled with darker rose `#8A4B58` (white text 6.5:1) | Brand rose `#A96673` on cream is 4.0:1, white on it 4.3:1 — below 4.5 for body text. |
| Mirror copy | “Copy left brow to right” copies controls and calls engine `mirrorLeftToRight()`; later slider edits rebuild from the measured base | Undo restores the previous right controls and shape. |
| Zoom | Engine zoom stepped over 180 ms (6 steps) | Preview and outline share one transform each frame. |
| Voice | Speak step → wait 0.3 s → on-device recognition only; debounced; session/step token | Falls back to tap when on-device model or permission is unavailable. |
| Device filtering | `UIRequiredDeviceCapabilities`: arkit, front-facing-camera | Does not guarantee TrueDepth; runtime check shows the unsupported screen. Verify App Store filtering separately. |
| Storage | Application Support/EvenLocal, complete file protection, excluded from backup, staging dir cleaned at launch | Index JSON written atomically after media is in place. |
| Measurement flow (27 Nov) | Hybrid: automatic live detection (median of ~24 head-local samples) → frozen frame zoomed ×2.4 per brow → wearer confirms or corrects start/arch/tail/top/bottom (drag or 0.5 pt nudges) → corrected outline becomes the measured baseline → live view only follows it on the 3D mesh | Edge finding on moving low-res video was the weak point; a frozen, zoomed, wearer-checked still is far more reliable. Photo upload rejected for measurement: no metric depth and camera-roll selfies may be mirrored. |
| Verified scans | A wearer-verified outline may be scored even if automatic edge confirmation was weak | Live confirmation is still required before removal guidance. |
| Visual language (27 Nov) | Light, brand-owned appearance (`UIUserInterfaceStyle` Light); New York serif for display text, SF for reading; near-black pill primary buttons with cream text; hairline secondary pills; frosted dark glass for everything over the camera; uppercase tracked eyebrow labels; plan cards with a "Best value" badge | Dark mode turned the cream brand brown and the rose buttons low-contrast. Serif display + restrained palette reads premium; ink buttons have 15:1 contrast. |
| Quiz | "Skip" in the quiz header; answers given are kept; Home offers "Personalise my guide" | The 8-question quiz blocked the map; removal suppression still defaults to the safe side when answers are missing only where the rules say so. |
