# AGENTS.md

Notes for coding agents working in this repository.

## Layout

A plain Swift package, no Xcode project and no third-party dependencies.

- `Sources/DeliveryHubCore`: everything that isn't UI, with tests in `Tests/DeliveryHubCoreTests`.
  The delivery model and its file, the sections of the list, the carrier and shop catalogue
  (`BuiltInCarriers.swift`), carrier detection from a tracking number, tracking links, the
  tracking services' clients (17TRACK and Ship24, in `Tracking/`) and their schedule, reminders,
  and the update, debug-log and donation logic.
- `Sources/DeliveryHub`: the SwiftUI menu bar app. `DeliveryStore` owns the deliveries and the
  form's draft, `TrackingController` talks to the tracking services, `SettingsStore` holds the
  preferences.
- `scripts/build-app.sh` assembles and ad-hoc signs `build/Delivery Hub.app`; `scripts/make-dmg.sh`
  packs it; `scripts/make-icon.swift` redraws `Support/AppIcon.icns`.

Run `swift test` before finishing a change, and `scripts/build-app.sh` when the app target changed.

## Things that must stay true

- The tracking keys (17TRACK's, Ship24's) live in the keychain and are never logged. PINs are
  never logged. Tracking numbers are shortened in the log (`DeliveryFormatting.redacted`).
- Only the tracking number, and the postcode where a carrier needs it, is sent to a tracking
  service. Titles, shops, PINs and notes never leave the Mac.
- Without a key the app makes no network request except the update check.
- The form lives inside the menu window, never in a sheet or a popover: the menu window closes
  when another window takes the keyboard. The draft is kept in `DeliveryStore.editor` so it
  survives the menu closing.
- The clipboard is read only on the user's own click (macOS tells users when an app reads it
  unasked).
- A parcel stays with the service it was registered with, whichever is chosen in Settings
  (`TrackingRouting`): registering it with the other would spend a second registration on it.
- A delivery removed here is not stopped at the tracking service: a stopped number can't
  simply be registered again.

## Carriers

Add or change a carrier in `BuiltInCarriers.swift`: an id that never changes (deliveries are
saved with it), the brand color, the tracking link with `{code}` (and `{postcode}` where the
page needs it), and the 17TRACK carrier key (Ship24 works the carrier out by itself). Add its
number pattern to `CarrierDetector` only if the pattern is distinctive, with one positive and
one negative test in `CarrierTests`.
`CarrierTests` also checks every link template fills in to a valid URL.

## Every change is a release

Every change that lands on `main` ships as a new version, and Homebrew users only get it once
the tap serves it. So every PR:

1. Bumps the version in the same PR: raise the last number of `X.Y.Z` by one (`1.0.1` to
   `1.0.2`) unless asked for a bigger bump, raise the build number by one, and update the
   version badge at the top of [`README.md`](README.md) to the new version.
2. Is followed by a PR on [neteinstein/homebrew-tap](https://github.com/neteinstein/homebrew-tap)
   that feeds the new version to Homebrew, as described next.

## Screenshots

The README shows screenshots of the menu, the form, the menu bar item and Settings, rendered
from the app with sample deliveries (`DemoMode.swift`). After changing how any of those look,
run `scripts/screenshots.sh` (needs `cwebp`: `brew install webp`) and commit the new
`docs/screenshots` in the same PR.

To look at the app with the sample deliveries without touching your own:

```bash
open -n --env DELIVERY_HUB_DEMO=1 "build/Delivery Hub.app"
```

## Bumping the version

The version is `CFBundleShortVersionString` (and the `CFBundleVersion` build number) in
[`Support/Info.plist`](Support/Info.plist). The version badge at the top of
[`README.md`](README.md) repeats `CFBundleShortVersionString` in both its alt text and its
URL, so change both whenever the version changes. Homebrew users only get a new version when
the formula in the tap changes, so **every version bump must be followed by a PR on
[neteinstein/homebrew-tap](https://github.com/neteinstein/homebrew-tap)** that updates
`Formula/delivery-hub.rb`. A bump isn't done until the tap serves it.

1. Cut the bump's branch from the current `main` and push it before touching the tap. The
   formula pins a commit archive, so the pinned commit has to exist on GitHub. Pin the branch
   head (`git rev-parse HEAD`): PRs here are merged with merge commits, not squashed, so that
   commit ends up on `main`. If the branch gets more commits before it merges, re-pin.
2. In the tap's `Formula/delivery-hub.rb`, set:
   - `url` to `https://github.com/neteinstein/DeliveryTracking/archive/<commit on main>.tar.gz`
   - `version` to the new `CFBundleShortVersionString`
   - `sha256` to the output of `curl -sSL <url> | shasum -a 256`

   Also carry over anything else that changed in
   [`packaging/homebrew/delivery-hub.rb`](packaging/homebrew/delivery-hub.rb) since the last
   update: apart from the header comment and the `url`/`version`/`sha256` pin (plus `revision`,
   which belongs to the pin and lives only in the tap), the two files are identical.
3. Check that the archive builds the way the formula builds it: extract it into an empty
   directory and run `scripts/build-app.sh --disable-sandbox` there.
4. In the tap, commit as `delivery-hub <version>` on a branch `delivery-hub-<version>`, push
   it, and open a PR against the tap's `main` that links the app PR. Merge the app PR first,
   then the tap PR.

The update check in the app reads the tap's formula for Homebrew installs, and the newest
GitHub release (or `Support/Info.plist` on `main`) for the others: see `UpdateChecker.swift`.
