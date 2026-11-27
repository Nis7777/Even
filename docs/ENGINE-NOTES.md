# BrowTracking engine — integration notes and items to verify on device

## Host changes made to the package
* `BrowCamera.imageToViewTransform()` (public): capture-pixel → view transform for the displayed packet, used to convert `mappingLines()` segments into `captureFrame()` pixels for the artist export.
* **Mirroring (device bug, 27 Nov):** the engine always mirrored the oriented camera image, assuming the front buffer is a camera's-eye view. On the first device test the preview was not a selfie mirror. The engine now reads the reflection in ARKit's own portrait `displayTransform` (determinant < 0 ⇒ buffer needs mirroring) and mirrors only then. `captureFrame()` flips once when needed so captures stay unmirrored. The debug overlay prints `trueView` and whether the face geometry agrees.
* **Side naming:** observations are ordered wearer-left/right from that same orientation and the face pose instead of Vision's `leftEyebrow/rightEyebrow` names; `mappingLines()` picks the eye under each brow by position.
* **Calibration never filled (device bug, 27 Nov):** any single failing frame (tiny motion, one missed Vision column, a forehead twitch) wiped the hold. Now failing frames are skipped and named, samples (head-local, so pose-invariant) are kept, and only a failure lasting > 3 s discards them. Progress = accepted samples / 24, minimum 1.5 s. Movement tolerance 12 mm / ~6° between observations; distance 22–52 cm; yaw ±12°.
* **Edge tracing:** up to two of nine columns per brow may fail and are interpolated; column search radius widened to 22 % of brow width; contrast floor 7.
* **Validity after lock:** a single missed Vision result no longer marks a side obscured; a gap > 0.6 s does. Residual limit max(4 px, 8 % of brow width).

## Items to check with a device reproduction (not yet observed — flagged from reading the code)
1. **Vision side naming.** `Observe.rings` and `mappingLines` use `landmarks.leftEyebrow/leftEye/leftPupil` for anatomical left (index 0). Confirm with a washable mark on the wearer's left tail that index 0 really is the wearer's left in the live view, the score, and exports. The app itself never relies on Vision left/right naming (progress anchors are sorted by image x).
2. **Guidance is free text.** `TrackingResult.guidance` strings are matched by keyword in `ScanCue` to give one specific instruction. A typed reason enum from the engine would be safer for localisation.
3. **Exposure/backlight.** There is no separate face-vs-surroundings exposure check; low contrast surfaces as “Show both brows in even light”. The app offers manual placement after 6 s of that state.
4. **Main-thread drawing.** `BrowCamera.draw(_:)` redraws the full camera image on the CPU for every packet. Measure frame time, heat and memory on the oldest supported phone during a 10-minute mirror session.
5. **Debug overlay.** Projected contours come from the engine; independent observed Vision edges are internal to the engine and are not exposed, so the debug overlay shows residuals, state, timestamps, rate and hint only.
6. **`moveHandle` distance guard.** Drags farther than 25 % of brow width from the current point are ignored silently; the editor re-reads handle positions after each move.
7. **`restore()` translation limit** is 5 mm; next-day refits that fail show the refit prompt.

## Second device pass (27 Nov, evening)
* **Outline follows the face like a filter.** After the fit, the contour is drawn from the pinned 3D mesh on every tracked frame. Vision no longer hides it; it only confirms it. A side Vision can't confirm reports `.obscured` (removal steps and Stray Finder pause); losing the face is the only thing that resets the fit. Previously a 1.3 s confirmation gap discarded the whole fit.
* **Turn check removed from the lock gate** (owner request): the state goes straight to `.locked` after the hold. Yaw coverage is still recorded internally. This deviates from contract item 2; restore it if device accuracy data shows it is needed.
* **Thinner, tighter outline:** stroke 0.75 pt white over a 1.6 pt soft halo; brow band capped at 28 % of brow width and grown toward the darker side, so it no longer spills into the eyelid or brow-bone shadow.
* **Brow Map:** retries `mappingLines()` for ~3 s on fresh frames before reporting failure.
* Handle editing is no longer cancelled by a brief `.obscured`.

## Hybrid measurement (27 Nov)
* New `BrowCamera.commitEditedBaseline()` adopts the outline edited on the frozen frame as the measured baseline and returns recomputed mm measurements (uses the existing `Tracker.manual`). New `isEditing`.
* The app drives `beginEditing()` → `moveHandle()` with a smooth column fall-off (start/arch/tail move both edges; top/bottom move one edge) → `commitEditedBaseline()`. Engine zoom (2.4×, active side) works on the frozen packet, so editing happens on an enlarged view with the exact projection.
* Salon capture saves while the checked frame is still frozen, so the stored contour is exactly the verified one; `measured` stays the automatic base so later `restore()` compares like with like.
* **Sharpest frame:** every accepted calibration sample is scored by brow-region Laplacian variance × a frontal-pose factor (−30 % at the 12° yaw limit). `beginEditing(sharpest: true)` freezes the review on that frame, with the base contour projected through that frame's own mesh, so the still, the contour and the mesh are from the same instant. Used by the scan review and salon capture; picker fine-tuning freezes the current frame.
* Possible next step (needs device testing): `ARSession.captureHighResolutionFrame` if the face-tracking configuration supports it.

## Review independent of live tracking; corrections carried forward (27 Nov, night)
* While editing, the engine ignores live packets entirely. The frozen packet holds its own image, mesh and contour, so bringing the phone close (which can drop face tracking) no longer cancels the review.
* `Tracker.reference` keeps the automatic outline after the wearer corrects `base`. Live confirmation and profile registration compare against the reference, so an intentional correction never reads as a tracking error.
* `savedProfile().measured` is now the automatic reference; `restore()`/`adoptVerifiedBaseline()` register automatic-to-automatic and then apply the saved/corrected contour.
* New `adoptVerifiedBaseline(_:)`: the app stores the verified outline from the scan and adopts it on the next fresh lock in the map, picker and mirror, so they start from the corrected brows.
* Editor: Start / Arch / Tail labelled points (Arch is the highest point of the top edge), Thinner/Thicker (1 pt per tap, tapered), zoom 1.2–3×, half-point arrow nudges. The separate top/bottom dots were removed.

## Outline detail and editor v3 (27 Nov, night)
* `Observe.samples` 9 → 13 points per edge (up to a quarter of columns may be interpolated). Profiles saved with 9-point shapes fail registration and ask for a refit.
* Live drawing, stills, exports and the welcome art use the same closed centripetal Catmull–Rom curve through the contour points (geometry unchanged at the points).
* Editor: six independent points — start top, start bottom, top middle, arch, under arch, tail (tail moves both end points). Pinch to zoom (1–3×), tap to select, 0.5 pt arrow nudges, Thinner/Thicker.

## Full-resolution frozen still (27 Nov, night)
* The session uses `ARFaceTrackingConfiguration.recommendedVideoFormatForHighResolutionFrameCapturing` when available.
* `beginEditing()` immediately freezes the best video frame, then calls `ARSession.captureHighResolutionFrame`. When the still arrives it replaces the frozen frame: oriented, downscaled to ≤ 3000 px (`stillMaxDimension`), with the outline re-projected through that still's own face mesh (`FaceFrame.scaled(by:)` scales intrinsics and pixels). `onFrozenFrameChanged` lets the editor re-read handle positions. Exports and touch-up baselines then use the full-resolution image.
* If the device can't capture a still, the video frame stays. Verify on device: capture latency, memory, and that the outline lands exactly on the brow in the upgraded still.
* **Photo before the screen changes:** people pull the phone in as soon as the review appears, so the still is now taken first. `captureStill()` accepts it only if the face-to-camera pose stayed within 8 mm / ~4° from request to arrival and still matches the live pose; the app retries up to 3 times ("Hold still a moment longer"), gives a light haptic, then `beginEditing()` freezes on that still. After-the-fact upgrades (picker fine-tune) are applied only if the pose is unchanged since the freeze.
