# CLAUDE.md

Card Tally (working name) is an iPhone app that scores the card game Flip 7 from a photo of a player's cards.
It is for families, including young children and players with learning disabilities. Everything stays on the phone.

## Status

- Phase 1, scoring and card recognition (`CardTallyCore`): built, awaiting a check against the owner's own photos.
- Phase 2, the one-phone app (`CardTally.xcodeproj`, SwiftUI, iOS 18+): built, tested in the simulator; the live camera still needs testing on a real iPhone.
- Phase 3, joining a game from other phones with a key (Network framework, no server): not started.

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

## App structure

- `Services/GameStore.swift`: every game, one JSON file each. Views read by ID and change games only through `update`,
  which is where Phase 3 networking should hook in.
- `Features/Scoreboard`: the grid, round flow and results. `Features/CardEntry`: scoring one player for one round.
  `Features/Scan`: camera and photo library, returning a `CardRecognizer.Result`.
- New files in `CardTally/` join the Xcode target automatically (synchronized folders).
- Keep large text sizes and VoiceOver working: every score cell speaks the player, round, points and total.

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
- Measure before and after any change. Keep some photos aside that are never used for tuning.

## Conventions

- No third-party libraries. Use a neutral name and original artwork: Flip 7 is a trademark and the app may go on the App Store.
