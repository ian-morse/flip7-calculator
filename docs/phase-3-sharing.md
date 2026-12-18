# Phase 3: playing one game from several phones

Friends at the same table join the owner's game from their own phones and score themselves. Phones talk to each other
directly. There is no server and no account, and nothing leaves the room.

## Decisions

- **Phone to phone only.** Apple's Network framework, with Bonjour to find games and peer-to-peer Wi-Fi turned on, so
  phones connect whether or not they share a Wi-Fi network. Joining from another house is out of scope: that would need
  a server.
- **The owner's phone holds the real game.** Guests send requests and the owner's phone checks each one, applies it
  and sends the whole game back to every guest. Guests never change their copy themselves.
- **Guests edit only their own score in the current round.** The owner can edit anything, as today. Nothing needs
  locking, because past rounds are never editable by guests.
- **One player per guest phone.** A guest claims a player the owner added, or adds one new player.
- **The PIN encrypts the connection.** It is the pre-shared key for TLS, as in Apple's "Building a custom peer-to-peer
  protocol" sample. A wrong PIN can't connect, and the traffic is encrypted. A 6-character PIN is
  enough for game scores but isn't strong: someone who recorded the traffic could work it out afterwards by trying
  every code.
- **Photos never leave the phone they were taken on.** Guests scan on their own phone and send only the cards.
- **Guests can't score while disconnected.** No offline queue, so there is nothing to merge.

## What players see

### Owner

- The scoreboard's More menu gets **Share Game**. It opens a sheet showing:
  - the PIN, large and spaced out (`C 7 K 4 R 9`). VoiceOver reads it one character at a time.
  - who is connected, with the player each phone has claimed
  - **Release** next to each claim, which sends that guest back to choosing a name
  - **Stop Sharing**, which disconnects everyone. Sharing again gives a new PIN.
- The first time, it asks "Which player are you?", which names the game for others nearby ("Ian's game").
- While sharing, the screen stays awake on the scoreboard, and a small "Sharing · 3 phones" label shows in the
  navigation bar. Tapping the label opens the same sheet.
- Removing a claimed player in Edit Players releases that guest's claim.

### Guest

- Home shows **New Game** and **Join Game** side by side.
- **Join Game** lists nearby games ("Ian's game") and has a **Type a Code** field. Choosing a game asks for its PIN.
  Typing a code alone tries each nearby game until one accepts it.
- Next comes **Who are you?**: the owner's players, with claimed players shown as taken and not tappable, plus
  **I'm not on the list**, which adds one new player by name.
- The guest's scoreboard is the same grid, updating live. Only their own cell in the current round can be tapped. The
  bottom bar has one big button, **Score Me**, which opens the usual score screen with scanning, picking cards, typing
  a score and marking a bust.
- The More menu has only **Leave Game**.
- When the owner's phone is gone, a banner says "Waiting for Ian's phone…" and scoring is disabled until it's back.
  Reconnecting is automatic.
- A finished game stays in the guest's Past Games, read-only.

## Network design

### Finding a game

- Service type `_cardtally._tcp`. `NWListener` on the owner's phone and `NWBrowser` on guests, both with
  `includePeerToPeer = true`.
- The service name is the owner's game name ("Ian's game"). The TXT record holds the protocol version and the game's
  ID, so a guest can find the same game again after a reconnect.

### The PIN

- Six characters from an alphabet without look-alikes: `ACDEFGHJKMNPQRTUVWXY2346789`. It has neither of 0/O, 1/I/L
  or 5/S, and no B or Z, so 8 and 2 can't be misread. That gives 27⁶, about 387 million codes.
- Entry ignores case and spaces. Any other character gets a gentle "That letter isn't used in codes" message.
- The PIN is created when sharing starts and saved with the game, so the owner's phone can restart and keep it.
- The key is HMAC-SHA256 of the PIN, as in Apple's sample, added with `sec_protocol_options_add_pre_shared_key`. The
  owner's phone counts failed handshakes and pauses briefly after several, to make guessing impractical.

### Messages

Length-prefixed frames through an `NWProtocolFramer`, each carrying one JSON message. Frames over 1 MB are refused.
Each guest request is wrapped in a `GuestRequest` with its own ID, and the owner's answer names that ID. News of
another player's change can arrive first, so the score screen waits for its own answer before closing.

Guest to owner:

| Message | Meaning |
|---|---|
| `hello(protocolVersion, deviceID)` | First message. `deviceID` is a UUID the guest keeps forever. |
| `claim(playerID)` | "I'm this player." |
| `addSelf(name)` | "I'm not on the list." Allowed once per device. |
| `setEntry(roundID, entry)` | Save my score. |
| `clearEntry(roundID)` | Clear my score. |
| `leave` | Leaving on purpose. |

Owner to guest:

| Message | Meaning |
|---|---|
| `game(sharedGame, answering?)` | After `hello`, and after every change to every guest. A returning device gets its old claim back. |
| `rejected(reason, answering)` | A request wasn't allowed: round over, name taken, and so on. Shown in plain words. |
| `released` | Pick a name again. |
| `goodbye(reason)` | Sharing stopped, or the guest's app version is too old or too new. |

Sending the whole game every time keeps guests simple and correct, since a game is a few kilobytes of JSON. Each
guest's copy says which players are taken and which one is theirs, but never which phone holds a player: a device ID
is all that identifies a guest, so it is never sent to anyone else. Rounds are
named by ID, not index, so a request can't land on the wrong round.

### Rules the owner's phone checks

These live in `ShareSession` in `CardTallyCore`, with no networking, so `swift test` can cover them, the same way
`CardInterpreter` is tested:

- `setEntry` and `clearEntry` are allowed only for the device's claimed player, only on the last round, and only while
  the game isn't over.
- `entry.playerID` must match the claim. The owner's phone never trusts a guest's score, only its cards, and works out
  points as usual. Cards must come from the game's deck, at most 30 of them, and a typed score must be between -999
  and 999, the same limit as the score screen.
- `claim` fails for the owner's player, or one another device holds, even while that device is away. The owner
  frees it with Release.
- `addSelf` needs a non-empty, unused name of 30 characters or fewer, and only one per device.
- If the owner and a guest both change the same score, the last change to reach the owner's phone wins.

### Staying connected

- iOS pauses the owner's app soon after it leaves the screen. While sharing, `isIdleTimerDisabled` keeps the screen on.
  When the app comes back, the listener restarts with the same PIN and game ID.
- Guests that lose the connection browse for the service whose TXT game ID matches, then reconnect with the saved PIN,
  retrying every few seconds.
- Claims are saved on the owner's phone by device ID, so a guest who returns gets the same player.

- The TXT record also carries a random share ID, new each time sharing starts. A returning guest that sees a different
  one knows its code is out of date and asks for the new one, without sending wrong guesses to the owner's phone.
- For a game found through Bonjour, Network never tells the guest that the code was wrong. It keeps trying other paths.
  `ShareClient` therefore gives up after 8 seconds, and the message covers both a wrong code and a phone out of reach.
- One wrong code can count as several failures on the owner's phone, one per network path, so `ShareThrottle` allows 20
  in a minute before pausing.

### Versions

`hello` carries `protocolVersion`. If it doesn't match, the owner's phone sends `goodbye(.versionMismatch)` and the
guest says "Update Card Tally to join this game" (or "Ask Ian to update Card Tally" when the guest's version is newer).

## Code changes

### `CardTallyCore`

- `Sharing/ShareMessage.swift`: the two message enums, `Codable`, plus `protocolVersion`.
- `Sharing/SharePIN.swift`: generating, normalizing and validating codes, and the key derivation.
- `Sharing/ShareSession.swift`: the owner's saved sharing state (PIN, owner's player, claims) and
  `handle(_:from:game:)`, which applies a request or says why not. Also the owner's actions: `release` and
  `dropClaims(missingFrom:)`.
- `Sharing/Transport/`, all on the main actor and `@Observable` where views will watch them:
  - `ShareFramer` and `ShareParameters`: length-prefixed messages over TCP with TLS keyed by the PIN, and peer-to-peer
    Wi-Fi turned on. Keepalives notice a vanished phone within about 10 seconds.
  - `ShareLink`: one connection carrying JSON messages.
  - `ShareServer`: the owner's side. It advertises the game, accepts guests, applies their requests through
    `ShareSession` and sends each guest their own view of the game. It also pauses joining after repeated wrong codes,
    using `ShareThrottle`. The owner's edits come in through `ownerChanged`, and guests' changes go out through
    `onGameChange` and `onSessionChange`.
  - `ShareClient`: the guest's side. It says hello on connecting, keeps the latest `SharedGame`, and has an `async send`
    that returns the owner's answer or throws the refusal. It doesn't reconnect by itself.
  - `ShareBrowser`: nearby games from Bonjour, with each game's ID and version, and `isLocalNetworkDenied`.
- Network is available on macOS, so tests run owners and guests over loopback (a direct `127.0.0.1` port, with no
  Bonjour and no permission prompt). The Bonjour test runs only with `CARDTALLY_TEST_BONJOUR` set.
- `Game` itself is unchanged, so saved games still load.

### App

- `Services/Sharing/ShareHost.swift`: owns the `ShareServer` for the game being shared. It saves guests' changes
  through `GameStore` and passes the owner's edits to `ownerChanged`. It must not send a guest's change straight back
  as if the owner had made it: `update` stamps `updatedAt`, so the two copies never compare equal.
- `Services/Sharing/ShareGuest.swift`: wraps `ShareBrowser` and `ShareClient`, and adds reconnecting. It finds the
  game again by the TXT game ID and calls `connect` every few seconds.
- `GameStore`:
  - After `update` saves a game that is being shared, it tells `ShareHost` to send the game to guests. This is the hook
    the CLAUDE.md already points to.
  - It keeps a small sidecar file per shared game (`<id>.share.json`). For the owner: PIN, game name and claims. For a
    guest: owner's name, PIN, game ID, device ID and claimed player. Guest copies are replaced only by messages from
    the owner, never by `update`.
- Scoring goes through one place. Today `ScoreEntryView` and `ScoreboardView` call `store.update` directly. Add
  `store.setEntry` and `store.clearEntry`, which update locally for the owner's games and send a request for guest
  games. `ScoreEntryView` waits for the owner's reply before closing and shows `rejected` reasons.
- `HomeView`: a Join Game button beside New Game, and guest games marked "Ian's game" in the list.
- New screens in `Features/Share/`: `ShareSheet` for the owner, `JoinView` with nearby games and code entry, and
  `ClaimPlayerView`.
- `ScoreGrid` takes an `editableCell` rule so guests can tap only their own current cell. VoiceOver labels for other
  cells stay as they are, and the guest's own cell adds "double-tap to score".

### Project settings

- `INFOPLIST_KEY_NSLocalNetworkUsageDescription`: "Card Tally finds games at your table so friends can score on their
  own phones. Scores stay in the room."
- `NSBonjourServices` (`_cardtally._tcp`) is an array, which build settings can't express. It is in
  `CardTally-Info.plist` at the top of the repo, set as `INFOPLIST_FILE`, and merged with the generated keys. It sits
  outside the synchronized `CardTally/` folder, so it isn't copied as a resource and needs no exception.
- Update the privacy text and `PrivacyInfo.xcprivacy` if needed. Nothing is collected or sent off the phone.

### Local Network permission

iOS asks once, and a "Don't Allow" makes browsing fail silently. `ShareBrowser.isLocalNetworkDenied` and
`ShareServer.State.localNetworkDenied` watch for the `PolicyDenied` DNS-SD error (-65570). This hasn't been seen on a
real phone yet, so check it in step 6. When it appears, show: "Card Tally needs Local Network to find games. Open
Settings › Card Tally and turn on Local Network." Include a button that opens Settings.

## Build order

Each step ends with its tests passing.

1. **Done.** **Rules and messages** in `CardTallyCore`: `ShareMessage`, `SharePIN`, `ShareSession`. Unit tests for every rule
   above, including a guest editing the wrong player, an old round or a finished game, a second `addSelf`, and taken
   names.
2. **Done.** **Transport** in `CardTallyCore`: framer, TLS-PSK, listener and connection. Loopback tests: right PIN
   connects, wrong PIN fails, too many wrong PINs pause joining, oversized frames and garbage close the connection, a
   reconnect gets the same claim back, and release, removal, leaving and stopping all reach the guest.
3. **Done.** **Owner side**: `ShareHost`, Share Game sheet, sending from `GameStore.update`, keep-awake, Info.plist,
   and the permission message. Sharing pauses when the app goes to the background and resumes with the same code,
   including after a relaunch. "New Game, Same Players" moves sharing to the new game with the same code. UI tests
   (`SharingTests`) run the app as the owner while the test runner plays a guest's phone with the real `ShareBrowser`
   and `ShareClient`.
4. **Built.** **Guest side**: Join Game, the nearby list, code entry, Who are you?, the guest scoreboard, sending
   scores from `ScoreEntryView` through `ShareGuest`, and the reconnect banner. UI tests (`GuestTests`) run the app as
   the guest while the test runner plays the owner's phone with a real `ShareServer`.
5. **Ending**: Stop Sharing, Leave Game, releasing claims, removing claimed players, and finished games kept for guests.
6. **Two real iPhones**, using the checklist below. Then update the CLAUDE.md.

## Testing on real phones

The simulators can't show the permission prompt, a locked screen or peer-to-peer Wi-Fi, so check these by hand:

- [ ] Join from the nearby list, and by typing the code alone.
- [ ] Wrong code: a clear message, and no connection.
- [ ] Both phones on different Wi-Fi networks, and with Wi-Fi off on both (peer-to-peer). Bluetooth may need to be on.
- [ ] Tap "Don't Allow" for Local Network: the help message appears, and works after turning it on in Settings.
- [ ] The owner locks the phone or switches apps mid-round: guests show the banner and reconnect on return.
- [ ] The owner force-quits and reopens: same PIN, guests come back with the same players.
- [ ] A guest scores with the camera, and the owner's grid updates within a second.
- [ ] A guest can't open another player's cell or an earlier round. VoiceOver says why.
- [ ] Owner and guest edit the guest's score at the same time: both phones end up showing the same score.
- [ ] Release, Remove Player, Stop Sharing and Leave Game each do what they say.
- [ ] The game ends: guests see the results and keep the game in Past Games.
- [ ] Largest text size and VoiceOver on the Share, Join and Who are you? screens.
- [ ] An older build joining a newer one gets the update message.

## Open questions

- **New Game, Same Players while sharing.** Decided: v1 ends sharing, and guests see "Ian started a new game" with a
  Join button for the same PIN. Moving guests over automatically, matching them by player name, could come later.
- **More than one owner.** If two families share games side by side, the nearby list shows both, which is fine. No
  other handling is planned.
- **Wi-Fi Aware.** Newer iOS versions add direct device-to-device APIs. Peer-to-peer Bonjour is enough for now, and the
  transport sits behind `ShareHost` and `ShareGuest`, so it could be swapped later.
