# Build and test report

Fill each row with build, device, OS, steps, expected, observed and evidence.

## Build
| Date | Xcode | Destination | Result | Notes |
|---|---|---|---|---|

## Unit and UI tests (simulator)
| Date | Suite | Passed / total | Notes |
|---|---|---|---|

## Device gates (Face ID iPhone required)
| Gate | Test | Device / iOS | Result | Evidence |
|---|---|---|---|---|
| 1 Tracking | Frontal hold, gentle yaw both ways, raised brow, hand cover + reacquire; marked left tail; uneven light; fine/light brows. Target (proposed): frontal median ≤ 1.5 mm, p95 ≤ 3 mm within ±15° yaw | | not run | |
| 2 Free check | Five independent neutral scans, spread ≤ 5 points; signed side/units vs manual annotation; play exported clip on phone; cancel share; rescan | | not run | |
| 3 Shape | Five volunteers find a shape; left→right transfer; free first style; artist export geometry | | not run | |
| 4 Mirror | Hands-free two-brow session; mic denied → taps; zoom keeps registration; grow-out & makeup-only have zero removal | | not run | |
| 5 Stray Finder | Five varied people vs reviewed images; misses/false positives by light & hair contrast | | not run | |
| 6 Memory | Next-day refit; profile change; decline reminders; delete photo; two-frame timelapse; erase all | | not run | |
| 7 Business | Sandbox purchase, trial-ineligible, restore, expiry, lifetime; closed paywall keeps free loop; large text, VoiceOver, Reduce Motion on small phone | | not run | |
| 8 RC | ~10 users unassisted: scan, save, return, share | | not run | |
