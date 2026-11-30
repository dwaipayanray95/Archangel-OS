# Archangel OS: notes for Claude

Archangel OS turns a rented VPS into a private cloud for beginners. The Flutter
app is in `app/frontend`. All work happens on `main`.

We are turning the app into a light OS: the shell first, then our own apps,
then an app store, and much later booting it on a real machine. The plan and
the status of every item are in `docs/os/ROADMAP.md`. How apps and app
permissions will work is in `docs/os/APP-PLATFORM.md`. Read the roadmap before
you start any OS work.

Read `docs/design/DESIGN.md` before you change any UI. Specs for individual
screens are in `docs/design/specs/`. `docs/design/prototype.html` is the
signed-off prototype: open it in a browser to see how a screen should look and
behave.

## How we work

1. A screen is designed in the prototype first and signed off by Ray. Then it
   gets a spec in `docs/design/specs/<screen>.md`.
2. Build only what the spec says. Do not redesign, rename or "improve" things
   on your own. If something in the spec is unclear or can't be done, stop and
   ask.
3. Do one screen or roadmap item per session. Commit when the tests pass,
   and update its row in `docs/os/ROADMAP.md` in the same commit.
4. Keep the engine: services in `lib/services/` (SSH, WireGuard, archangeld
   client, crypto, server registry) are not part of the redesign. Do not change
   their behaviour unless the spec says to.

## Commands (run in `app/frontend`)

```sh
dart format lib test              # width (140) comes from analysis_options.yaml; CI fails if unformatted
flutter analyze                   # must say "No issues found!"
flutter test                      # the whole suite must pass
flutter test test/shell_test.dart # one file
flutter run -d macos              # try it
```

Flutter is at `/opt/homebrew/bin/flutter`. v1 targets are macOS and Android.

## Code map

- `lib/ui/theme.dart`: the Halo theme. Use `context.ax` for colors
  (`ax.colors`), spacing (`ax.space`), radii (`ax.radii`) and text
  (`ax.typo`). Never hard-code colors, sizes or fonts.
- `lib/ui/components/`: shared widgets (`AxButton`, `AxCard`, `AxGlass`,
  `AxPill`, `AxListTile`, `AxPage`, `StatusBadge`, `ConfirmDialog`, `HelpTip`,
  state views). Import them all with `lib/ui/ui.dart`. Reuse these before you
  make anything new.
- `lib/ui/shell/`: app shell. Phone bottom bar, sidebar (Simple layout) and
  Desktop mode (`desktop_mode.dart`, `desktop_prefs.dart`,
  `desktop_customize.dart`).
- `lib/screens/` and `lib/ui/screens/<screen>/`: the screens. New screen code
  goes under `lib/ui/screens/<screen>/`.
- `lib/ui/apps/<app>/`: Archangel's own apps (Phase 2 in the roadmap; doesn't
  exist yet).
- `lib/data/app_state.dart`: section, layout, theme, accent.

## Tests: things that bite

- Use `pumpAppShell(tester, layout: ..., desktopPrefs: ...)` from
  `test/test_utils.dart` to test inside the shell. It defaults to the Simple
  layout at 1400×900.
- Widget tests run in a fake-async zone. Real file IO (`LocalKvStore`,
  `ServerRegistry`) must run inside `tester.runAsync`. A save queued outside
  it blocks every later store call and the test hangs.
- After `enterText`, call `pumpAndSettle` before the next tap. The field scrolls
  into view with an animation, and taps during it are ignored.
- Find widgets by `Key`, type or tooltip (`find.byTooltip`), not by semantics
  labels.
- If a test needs a fresh State, give the widget a `ValueKey`.
- Every screen must work at phone width (390), tablet width and inside a
  Desktop-mode window (as narrow as 340). Test the narrow width for overflow.

## Commits

Branch `main`. Use a short, plain-English subject that says what
changed for the user. Do not push without Ray's OK.

## Version: bump it with every piece of work

The whole product (app and server) has one version: `version: X.Y.Z+N` in
`app/frontend/pubspec.yaml`. Never edit it by hand. Use
`scripts/bump_version.sh <major|minor|patch|build>` from the repo root.

When a piece of work is finished (tests pass, ready to commit or merge),
bump the version in the same commit:

1. Pick the part from what changed for the user:
   - `patch`: bug fixes, small polish, wording, performance.
   - `minor`: a new feature, setting, screen or server endpoint.
   - `major`: never on your own. When a change looks major-worthy (e.g.
     the app or server stops working with older versions, setup or data
     must be redone, or a big milestone like 1.0 is reached), do the
     smaller bump, then suggest a major bump to Ray with a one-line reason
     and let him decide.
   - `build`: changes users can't see (docs, tests, CI, refactors).
2. Check whether the current version has been released yet:
   `git ls-remote --tags origin "v$(grep '^version:' app/frontend/pubspec.yaml | sed -E 's/version: ([0-9.]+)\+.*/\1/')"`.
   - Released (tag exists): bump the part from step 1.
   - Not released yet: the next release already gets this number. Run
     `build` only, unless step 1 needs a bigger bump than the one already
     made since the last release (e.g. last release 0.8.0, current 0.8.1,
     and you add a feature: run `minor` to get 0.9.0).
3. Say the new version in your summary to Ray (e.g. "Version 0.8.0+2 → 0.8.1+3").

Agents working in worktrees do not bump; whoever merges their work does it
once for the merged batch.
