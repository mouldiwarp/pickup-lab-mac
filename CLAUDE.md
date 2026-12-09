# CLAUDE.md

Pickup Lab is a native macOS app (SwiftPM, Swift 6.2, macOS 15+, no Xcode project) for people who measure guitar
pickups with a **Tonefinder** analyser: it syncs captures off the device over HTTP, keeps untouched backups, and
gives a library, comparisons, modelling tools and PDF reports. User docs are in `docs/` (start at `docs/README.md`);
`docs/building.md` covers building, signing and releasing.

## Who uses it (why changes are careful)

- **It's public and shared.** The Tonefinder's makers link to it from their website, and they have made their own
  Windows 10/11 clone of it. Keep behaviour stable, keep the docs and changelog current with every user-visible
  change, and don't add anything specific to the owner's own library or network.
- **Pickup Designer** (a private companion app) is a separate companion app that reads this app's
  library through `PickupLabCore`, pinned to an exact release tag. It was made separate on purpose so experimental
  modelling never touches this app. A change to the storage format (`Store`, `Models`, `Options`) needs a release
  here and then a pin bump there. Fields Pickup Designer needs but an older pinned core doesn't list (e.g.
  `coreLength` / `coreWidth`) it reads straight from `Pickup.construction`.

## Commands

```bash
swift build -c release && swift test
scripts/build-app.sh                       # dist/Pickup Lab.app + dist/PickupLab-<ver>.zip, signed and notarized
                                           # (scripts/local.env holds the signing settings; it rebuilds dist/,
                                           #  so quit the user's copy first)
```

Release (only when the user asks): changelog heading `## x.y.z` → `VERSION=x.y.z scripts/build-app.sh` →
`cp dist/PickupLab-x.y.z.zip dist/PickupLab.zip` → `git tag vx.y.z && git push origin vx.y.z` →
`gh release create vx.y.z dist/PickupLab-x.y.z.zip dist/PickupLab.zip --title "Pickup Lab x.y.z" --notes-file <notes>`.
The `PickupLab.zip` copy keeps `releases/latest/download/PickupLab.zip` (the website's Download button) working.
Unreleased work goes under `## Unreleased` in CHANGELOG.md.

## Running it during development

- The user runs `dist/Pickup Lab.app` with their real library. Never kill it;
  quit it with `osascript -e 'tell application id "io.github.pickuplab.PickupLab" to quit'` and wait before
  rebuilding. Launch your own copy and kill only its PID; screenshot it by PID (window capture), not by title.
- **Never write to the user's library while testing.** Point a copy at a scratch library with
  `PICKUPLAB_CONFIG=<config.json>` (its `dataRoot` a scratch folder). Other launch hooks (environment variables,
  AppModel.swift): `PICKUPLAB_SECTION=<Section rawValue>`, `PICKUPLAB_OPEN_PICKUP=<id>`, `PICKUPLAB_COMPARE=<ids>`,
  `PICKUPLAB_OPEN_BACKUP=<file>`.
- The bare `.build/release/PickupLab` binary uses the "PickupLab" defaults domain, separate from the bundled app's.
- Public screenshots (README, website) must not show the owner's paths or anything else personal.
- Don't poke the device beyond read-only GETs without asking; it's the user's analyser.

## Decisions worth remembering

- **Device values are never changed.** User edits are overrides in `Pickup.construction`; clearing one goes back to
  the analyser's value. Raw capture files and backups stay untouched.
- **Tone DNA of all 100s is "not rated"**, not real data (`Parser.swift`): such captures show Pickup Lab's estimate
  and don't calibrate it.
- **Output on the Tone Map** is √(inductance) as a percentage of the library median (voltage follows turns, L follows
  turns²). It ignores magnet strength and metal parts; the docs say so. It's the default X axis.
- **Compare table** marks highest / lowest with ↑ ↓, not colour: gold and teal are the pickups' own colours.
- **Device address** can be edited from the sidebar status panel as well as Settings, because home routers hand the
  Tonefinder new DHCP addresses and auto-detection doesn't find it.
- **Bulk Edit columns** use `TableColumnCustomization`, saved as JSON in `@AppStorage("bulkEditColumns")`.
  The app module's own `enum Section` shadows SwiftUI's: write `SwiftUI.Section` in views.
- **Performance:** switching sections was slow; Bulk Edit uses native pop-ups that only rebuild when their choices
  change (`FastPopUp.swift`). Keep heavy work out of view bodies.
- **Core length / Core width** (free fields, no device key) exist for Pickup Designer's turn-length model.

## Git

Public repo: commits use the mouldiwarp noreply identity (the global pre-commit hook enforces it). Commit, push,
tag or release only when asked.
