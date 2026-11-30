# Archangel OS roadmap

The plan for turning the Archangel app into a light operating system. Agents:
read this, then the spec for the item you are given. Build only what the spec
says.

Last updated: 30 Nov 2026 (Ray + Claude).

## Where we are going

Archangel today is an app (macOS, Windows, Android) that manages your own VPS.
On tablets and Macs it already looks like a small desktop: windows, a dock, a
launcher.

The goal is a light, portable **Archangel OS**: the same shell and apps,
eventually started directly on a computer instead of macOS. We get there in
this order:

1. **Finish the shell** inside the existing app (Phase 1).
2. **Build Archangel's own apps** inside the shell (Phase 2).
3. **Make it feel like the OS on a Mac**: full screen, opens at login
   (Phase 3).
4. Later: the **app store** (Phase 4).
5. Long-term backlog: **boot it for real** (Phase 5).

## Decisions made (don't reopen without Ray)

- **Three parts, three languages.**
  - Flutter/Dart: the shell and the apps.
  - The engine in `lib/services/`: SSH, WireGuard, archangeld client, crypto.
  - Go (`archangeld`): stays on the VPS as the server.
- **No Rust layer for now.** We looked at flutter_rust_bridge and turned it
  down. It's a second toolchain on every platform, and in the same process it
  isn't a security boundary. The rule it was meant to enforce is enforced in
  Dart instead: **UI code never does file, network or process work itself.**
  It calls a service.
- **Heavy work happens on the server, not the device**: document parsing,
  indexing, media processing. Go code in `app/backend`.
- **The macOS app stays unsigned** (no Apple developer account). Work around
  it, don't depend on it.
- **One version for everything.** See "Version" in `CLAUDE.md`.
- **Apps** come in three kinds: built-in, web app (`.axapp`) and server app.
  See `docs/os/APP-PLATFORM.md`.
- **Battery and speed:** Archangel on Linux won't beat macOS on a Mac. The
  reason for the real OS is control over the whole experience, not battery
  life.

## How work is done

1. Ray and Claude (orchestrator) pick the next item from this file.
2. Claude draws it in `docs/design/prototype.html` and writes
   `docs/design/specs/<item>.md` with status "draft".
3. Ray tries the prototype and signs off. The spec's status line becomes
   "signed off".
4. Ray starts an agent session with the brief Claude gives. **One item per
   session, on `main`.**
5. The agent builds it, runs `dart format`, `flutter analyze` and
   `flutter test`, bumps the version, and commits. **No push without Ray's
   OK.**
6. Claude reviews. Ray tries it on his Mac (`flutter run -d macos`) and OKs
   the push.
7. Update the status table below in the same commit.

## Status

Legend: ✅ built · 🟡 partly · 📝 spec drafted · ⬜ not started

### Phase 1: finish the shell

| Item | Status | Notes |
|---|---|---|
| Desktop mode: windows, dock, launcher, wallpaper, Customize | ✅ | `lib/ui/shell/desktop_mode.dart` |
| Window snapping (halves, quarters, thirds, maximise) | ✅ | `DeskSnap` |
| App switcher (⌘Tab) | ✅ | `_AppSwitcherHud` |
| Search / command palette (⌘K) | ✅ | `lib/widgets/command_palette.dart` |
| **Lock screen ("Choose a server")** | 📝 | `docs/design/specs/lock-screen.md`, waiting for sign-off. **Next.** |
| Notifications | 🟡 | `lib/widgets/notif_panel.dart` only lists live containers and services. Missing: real notifications (history, read/unread, pop-up toasts, any app can post one). |
| Workspaces (several desktops) | ⬜ | Switch with ⌃←/→ or a top-bar control. |
| Lock screen v2: password, auto-lock when idle | ⬜ | With the real OS (Phase 5). |

### Phase 2: Archangel's own apps

**Before the first app:** one session to set up the app structure:
- `lib/ui/apps/<app>/`
- a small `AxAppManifest` (id, name, icon, permissions)
- the launcher and dock reading apps from a registry instead of the fixed
  `AxSection` list.

Spec to be written: `docs/design/specs/app-structure.md`.

| Order | App | Likely approach | Status |
|---|---|---|---|
| 0 | App structure | see above | ⬜ |
| 1 | Text editor | Plain Flutter; opens and saves files on the server through `FilesService` | ⬜ |
| 2 | PDF viewer | `pdfrx` (macOS, Linux, Android) | ⬜ |
| 3 | Music | `media_kit`; playing from the server needs a streaming (HTTP range) endpoint in `archangeld` | ⬜ |
| 4 | Browser | Web view. Works on macOS; Linux web view support in Flutter is weak, so pick the package when we get there | ⬜ |
| 5 | Files: more features | From `TO DO : PIPELINE.txt` | ⬜ |
| 6 | Terminal: more features | From `TO DO : PIPELINE.txt` | ⬜ |

Other wishes from `TO DO : PIPELINE.txt` to place later: firewall (ufw)
rules in the app, plugins, Supabase, folder organisation.

### Phase 3: the OS feel on a Mac

| Item | Status |
|---|---|
| Full screen on start | ✅ (`WindowService.init(fullScreen: true)`, F11) |
| Open at login (macOS login item) | ⬜ |
| Kiosk option: hide the macOS menu bar and Dock while Archangel is in front | ⬜ |

### Phase 4: the app store

See `docs/os/APP-PLATFORM.md`. Order:
1. the `.axapp` format and the permission list
2. the JavaScript bridge
3. the store (catalog, install, update, remove)
4. server apps (install a Docker app and open it in a window)
5. a developer guide and a sample app

### Phase 5: boot it for real (long-term backlog)

Don't start without Ray.

- **Linux build check in CI** (`flutter build linux`), so nothing
  macOS-only slips in. Can be done earlier, any time.
- **Asahi Linux on Ray's Apple Silicon Mac** (M1/M2 are supported; check
  newer chips): minimal Fedora Asahi Remix, a small Wayland compositor, and
  Archangel as the desktop. Installs next to macOS.
- **Bootable USB** for PCs and Intel Macs (Apple Silicon can't boot Linux from
  USB).
- Running normal Linux apps (Firefox etc.) in Archangel windows. This is the
  only place native compositor code may be needed.
