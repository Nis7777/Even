# Camera and outline engine

A local Swift package for portrait iPhone use with ARKit front TrueDepth tracking. Add this directory as a local package and link the BrowTracking product. Add NSCameraUsageDescription to the host application. The product runs one ARSession and renders its camera image and the projected geometry under the same selfie/zoom transform. Keep the camera view in portrait in this release.

## Run the device lab

On a Mac with Xcode and XcodeGen, run the following inside this directory.

    cd Example
    xcodegen generate
    open BrowEngineLab.xcodeproj

Choose a development team and a connected Face ID iPhone. Run BrowEngineLab. Hold the phone at eye height about 30–40 cm away with both brows uncovered. Relax for two seconds, then turn slightly in both directions. The state should reach locked. Try zoom, lifted style, the Beta detector, deliberate partial cover and refit. Record the device, OS, lighting, side and motion for every failure. Turn on Developer Mode if required for your development signing. For the package tests, open Package.swift in Xcode, choose an iPhone simulator and run Product → Test. Camera testing requires a physical phone.

## App integration

Use the SwiftUI UIViewRepresentable and lifetime management in Example/Lab/Lab.swift as the starting point. Keep a single BrowCamera for the active camera journey. Call its public methods from the main thread. Call stop on exit and restart after returning to the foreground. Keep the host target in Swift 5 language mode initially. The engine processes at most one frame at a time and coalesces preview delivery on the main thread.

| Product action | Engine call or result |
|---|---|
| Scan | start(), then observe onUpdate. Present state, progress and guidance. Handle permissionDenied, unsupported, interrupted and failed explicitly. |
| Reveal score | On locked, use measurements.left/right and difference. Metric order is medial offset, peak height, peak position, tail length and median thickness, all in mm. Positive difference means anatomical left is larger. The product owns scoring and precision after validation. |
| Inspect placement | residualPixels is a per-side image-space fit residual. A missing value means no reliable comparison. Work in display points for UI controls. handlePositions(side:) returns the visible contour in clockwise or counterclockwise order starting at the medial upper edge. |
| Map | On a neutral locked frame call mappingLines(apply:true) once. It returns three disposable view-space segments per side and installs the proposed shape. Freeze the frame for showing these lines. Recompute after a layout change. Missing pupil/face reference returns nil. The outer iris edge is estimated. |
| Try-on | style(_:left:right:) uses per-side lift (fraction of brow width), thickness multiplier and tail multiplier. Set fillColor for a translucent preview. mirrorLeftToRight() reflects in face-local space. Keep the previous shape for Undo via useShape(_:). |
| Drag handles | Call beginEditing(), read handlePositions(side:), then moveHandle(side:index:to:) with coordinates in the view. Editing freezes the displayed packet. endEditing() resumes live projection. Reject a stale edit if tracking is interrupted. |
| Guided mirror | Set activeSide and zoom (1–3). Verify state is locked before giving removal guidance. Obscured hides the unreliable side. Longer loss requests a new hold. |
| Stray Finder | enableStrayFinder(true) performs a local dark-ridge search outside the contour with a temporal repeat check. Disable when leaving the feature and for grow-out. Yellow dots indicate candidates. |
| Save/restore | Encode savedProfile() locally while locked. For a new salon capture, begin from freshly calibrated unedited brows. Decode the profile and call restore(_:) **after** a fresh lock. Require a visual fit check and handle false by requesting refit. Each saved shape has a version field. |
| Touch-up | At save time capture touchUpReference(revision:) with the same profile revision ID. Compare a later locked frame using touchUpCandidates(_:revision:). Only present repeatable candidates on well-aligned captures. This measures added local darkness. Lighting, makeup and fine hairs affect it. |
| Capture/export | snapshot() renders the precise selfie crop and current guides at view resolution. For clean progress photos or high-resolution video assets, use captureFrame() and the accompanying upright pixel contours. The host owns encoding, retention, permissions and deletion. |

## Physical acceptance before release

1. Mark the wearer's left tail with a washable pencil. Verify the side, preview, tap positions and exported orientation in normal and zoomed views. Compare observed start, apex and tail in independently marked frames while turning and smiling. Inspect real contours visually, including their thickness.
2. Record five independent neutral scans per person and report metric spread, confidence failures and time to lock. Compare a known distance with an external reference before choosing displayed precision. Vision landmarks are sparse and the mesh approximates the skin under the hair.
3. Test partial hand cover, full cover, sudden motion, leaving frame, a new person entering frame, dim backlighting and an incoming interruption. Verify recovery and absence of stale overlays. Check main-thread frame time, retained frames, heat and memory on the oldest supported phone during a ten-minute session.
4. Capture a salon outline, edit one side, restore on the next day and compare against the original. Test multiple brow thicknesses, hair colors and skin tones. Evaluate Stray Finder and touch-up false positives independently from tracking.

## Verification at handoff

Swift 6.0.3 frontend syntax parsing covers engine, example, manifest and test sources. The standalone geometry check executes the package's actual perspective-correct triangle intersection math on Linux, including valid, outside, degenerate and behind-camera cases. XCTest includes pin deformation, invalid indices and mm-scale measurements. Apple SDK type checking, Xcode build, XCTest execution, device timing, accuracy and camera orientation remain unverified here. Detector thresholds, fit tolerances, mapping estimates and fill appearance are initial implementations requiring device evaluation. For manual initialization, call beginManualPlacement() on a tracked holdStill frame. Collect start, arch and tail handles plus thickness on the frozen view for each brow, then call fitManual(controls:thickness:). Placement still requires an independent live fit check before removal guidance. Low contrast can prevent automatic verification even after manual placement.

