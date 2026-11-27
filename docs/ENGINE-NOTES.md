# BrowTracking engine — integration notes and items to verify on device

## Host change made to the package
* `BrowCamera.imageToViewTransform()` (public): returns the engine's existing pixel→view transform for the displayed packet. Needed to convert `mappingLines()` view segments into the pixel space of `captureFrame()` for the artist export without duplicating display math. No behaviour change.

## Items to check with a device reproduction (not yet observed — flagged from reading the code)
1. **Vision side naming.** `Observe.rings` and `mappingLines` use `landmarks.leftEyebrow/leftEye/leftPupil` for anatomical left (index 0). Confirm with a washable mark on the wearer's left tail that index 0 really is the wearer's left in the live view, the score, and exports. The app itself never relies on Vision left/right naming (progress anchors are sorted by image x).
2. **Guidance is free text.** `TrackingResult.guidance` strings are matched by keyword in `ScanCue` to give one specific instruction. A typed reason enum from the engine would be safer for localisation.
3. **Exposure/backlight.** There is no separate face-vs-surroundings exposure check; low contrast surfaces as “Show both brows in even light”. The app offers manual placement after 6 s of that state.
4. **Main-thread drawing.** `BrowCamera.draw(_:)` redraws the full camera image on the CPU for every packet. Measure frame time, heat and memory on the oldest supported phone during a 10-minute mirror session.
5. **Debug overlay.** Projected contours come from the engine; independent observed Vision edges are internal to the engine and are not exposed, so the debug overlay shows residuals, state, timestamps, rate and hint only.
6. **`moveHandle` distance guard.** Drags farther than 25 % of brow width from the current point are ignored silently; the editor re-reads handle positions after each move.
7. **`restore()` translation limit** is 5 mm; next-day refits that fail show the refit prompt.
