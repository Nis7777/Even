# Release configuration checklist

## Owner inputs (blocking)
- [ ] Final app name (replace “Even” in INFOPLIST_KEY_CFBundleDisplayName, export end card, paywall copy)
- [ ] Release bundle ID, team, signing identity (kept out of the repo)
- [ ] Product IDs in App Store Connect; update `ProductCatalog` and `Brow.storekit`
- [ ] Storefronts, localized subscription terms, support URL, privacy policy URL
- [ ] Approved brand images and consented screenshot sessions
- [ ] Destination GitHub repository

## Engineering before submission
- [ ] All device gates in TEST-REPORT.md pass or are logged as open release issues
- [ ] Score ranges, confidence limits, preset table and removal guidance tuned on real observations (bump versions)
- [ ] Verify the oldest intended Face ID iPhone before freezing iOS 17
- [ ] Inspect installed icon on light/dark/tinted Home Screens, Settings and a reminder
- [ ] Release build: no fixture imagery, forced premium or simulated scores (all behind `#if DEBUG`)
- [ ] Privacy nutrition label: no data collected; camera processed on device
- [ ] Reviewer notes: physical Face ID device required; free scan path; closeable paywall; mirror under Home → My shape
- [ ] Version/build numbers set; archive with Release scheme
