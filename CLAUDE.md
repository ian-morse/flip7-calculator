# CLAUDE.md

Card Tally (working name) is an iPhone app that scores the card game Flip 7 from a photo of a player's cards.
It is for families, including young children and players with learning disabilities. Everything stays on the phone.

## Status

- Phase 1, scoring and card recognition (`CardTallyCore`): built, awaiting a check against the owner's own photos.
- Phase 2, the one-phone app (`CardTally.xcodeproj`, SwiftUI, iOS 18+): built, tested in the simulator; the live camera still needs testing on a real iPhone.
- Phase 3, joining a game from other phones with a key (Network framework, no server): in progress, see
  `docs/phase-3-sharing.md`. Sharing and joining are built but untested on real iPhones.

## Commands

Run from `CardTallyCore/`:

```bash
swift test                                        # unit tests, on the Mac
swift run -c release recognize-cards Photos       # recognition accuracy on real photos
```

`Photos/` is git-ignored, so photos stay local. `answers.txt` lists the cards in each photo.

UI tests (`CardTallyUITests`) play whole games. Run them in Xcode or with
`xcodebuild test -scheme CardTally -destination 'platform=iOS Simulator,name=iPhone 17'`, which needs Xcode's matching
iOS platform component. `testScanPhoto` is skipped unless the test runner has `CARDTALLY_TEST_PHOTO`, the path to a photo
of 1, 5, 8, 4, 10 and x2 from the original deck. Debug builds also read `CARDTALLY_TEST_STORE` to use an empty game folder.

`SharingTests` runs the app as the owner and plays a guest's phone from the test runner, which links `CardTallyCore`.
`GuestTests` does the reverse. There, never use `waitForExistence`: it blocks the main queue, where the test's
`ShareServer` runs. The core sharing tests connect owners and guests over loopback. The one Bonjour test runs only with `CARDTALLY_TEST_BONJOUR=1`
set, since it depends on the Mac's network.

## App structure

- `Services/GameStore.swift`: every game, one JSON file each. Views read by ID and change games only through `update`,
  which reports each change through `onChange`. Changes from other phones come in through `apply`, which doesn't
  report them, so they aren't sent straight back. Sharing state is kept in a `Sharing/` folder beside the games.
- `Services/Sharing/ShareHost.swift`: shares one game at a time through `CardTallyCore`'s `ShareServer`. It pauses when
  the app goes to the background and resumes when it comes back. `Features/Share`: the Share Game sheet.
- `Services/Sharing/ShareGuest.swift`: joins one game at a time from another phone, and reconnects when the connection
  drops. A guest's copy is a normal saved game with a `GuestRecord`. It is shown by `GuestScoreboardView`, and changes
  only through `GameStore.receive`, never `update`.
- `CardTally-Info.plist` holds only `NSBonjourServices`. Everything else in Info.plist comes from build settings.
- `Features/Scoreboard`: the grid, round flow and results. `Features/CardEntry`: scoring one player for one round.
  `Features/Scan`: camera and photo library, returning a `CardRecognizer.Result`.
- New files in `CardTally/` join the Xcode target automatically (synchronized folders).
- Keep large text sizes and VoiceOver working: every score cell speaks the player, round, points and total.
  Navigation bar buttons ignore `accessibilityLabel` on a plain `Label`. Use a custom view, as the sharing button does.

## Scoring rules

- Original: sum the numbers, x2, add the + cards, then +15 for a Flip 7 (seven number cards; the 0 counts).
- Vengeance: sum, ÷2 rounded down, subtract the - cards (never below 0), then +15 for a Flip 7.
- Vengeance Zero: the round scores 0, or 15 with a Flip 7. Lucky 13 allows one other 13.
- Hands that can't legally happen are reported as `issues`, never silently corrected.
- Totals are always computed from rounds, never stored.

## Card recognition

- The printed word ("ELEVEN") decides a number card. The ornate numerals are misread too often to trust.
- Modifiers are found by their orange or red patch, then read in several colour channels that vote. `÷2` and `x2` often read as "82".
- `x2` is often read as "+2", so `SymbolShape` judges the symbol by its stroke angles. Where shape and text disagree the
  card is flagged for review: this hasn't been checked against real photos yet.
- `CardInterpreter` has no image access, so recognition rules can be unit tested with plain text fragments.
- Anything below `CardRecognizer.reviewThreshold` must be shown to the player to check.
- Text recognition passes take nearly all the time, and Vision gains only about 10% from running them side by side, so
  speed comes from doing fewer. A + or - card whose first looks all agree skips the rest
  (`CardInterpreter.isSettled`). A 2 always gets every look.
- Avoid Swift loops over full-size pixels: they are many times slower in debug builds. Use Accelerate.
- Measure before and after any change. Keep some photos aside that are never used for tuning.

## Conventions

- No third-party libraries. Use a neutral name and original artwork: Flip 7 is a trademark and the app may go on the App Store.
