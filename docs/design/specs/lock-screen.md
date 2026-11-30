# Spec: Lock screen ("Choose a server")

Status: **draft, waiting for Ray's sign-off.** Do not build until this line
says "signed off".

Design reference: `docs/design/prototype.html`. Use **Later launch** in the
prototype bar to see it, or the lock button in the Desktop top bar. Pick
`old-vps` to see the error state. The prototype shows a provider and city
under each server name (sample data). The app has no such field, so it shows
the server's address (`host`) there instead.

Goal: when Archangel opens, show a lock screen with the time and a list of the
user's servers. Picking one opens the desktop for that server. The user can go
back to it at any time ("Lock screen").

Today the lock screen is where you **choose a server**. When Archangel OS runs
as a real operating system (see `docs/os/ROADMAP.md`), the same screen becomes
the **user lock screen** with a password. So build it as its own screen
(`LockScreen`), not as a variant of the server sheet.

**This is not a security feature yet.** There is no password, and the wording
must never suggest the app is protected. ("Lock the app" with Touch ID in
Settings → Security is a separate, later feature. Don't build it here.)

## Engine facts (read before building)

- Servers: `ServerRegistry.profiles`, `activeId`, `active`, `byId`.
  `ServerProfile` has `id`, `name`, `host`, `sshHost`. There is **no**
  provider/location field and **no** "last used" date. Don't add them.
- Switching: `switchToServer(id, registry:, wg:, backend:)` in
  `server_registry.dart`. It throws if the new server can't be brought up, and
  then restores the previous one. `switchServerWithFeedback` /
  `openAddServer` in `lib/ui/shell/server_switcher.dart` show how the UI calls
  it.
- Reachability: `ArchangeldConnection.checkReachable({timeout})` never throws.
  Afterwards `reachable` is `true`, `false` or `null` (not checked).
- Only the **active** server's status can be known. The others have no tunnel
  up, so show no status for them.
- Polling is driven by `_syncPolling` in `archangel_shell.dart`.
- Hotkeys: `HotkeyService.onSummon`, `onQuickTerminal`, `onSwitchServer` are
  set in `_ArchangelShellState.initState`.
- No engine change is needed. Don't change `lib/services/`.

## Where it lives

- New code: `lib/ui/screens/lock/lock_screen.dart`.
- State in `AppState` (`lib/data/app_state.dart`):
  - `bool locked` (not saved).
  - `bool lockOnStart`, saved under `appearance_lock_on_start`, default
    **true**.
  - `lock()` and `unlock()`.
  - On load: `locked = lockOnStart`.
- The lock screen is an overlay at the top of the `Stack` in
  `ArchangelShell.build`, above the palette and notification panel. The shell
  stays built underneath, so windows, terminal sessions and scroll positions
  survive locking.
- When the user has no servers, the setup landing shows as today
  (`_RootRouter`). No lock screen.
- At start, the boot animation (`BootGate`) plays over the lock screen and
  fades into it. Nothing to change in `BootGate`.

## Layout

Full-screen and solid, so nothing of the desktop shows through. Background is
the current Desktop wallpaper (`DeskWallpaperView` with `DesktopPrefs`).
Contents in a centred column, top to bottom:

1. `AxWordmark`.
2. **Clock**: current time, Inter weight 300, 88 px (64 px when the width is
   under 720). Use the device's 12/24-hour setting
   (`MediaQuery.alwaysUse24HourFormatOf`). Below it the **date**, e.g.
   "Monday, 30 November", 16 px, `textMuted`. It updates every minute.
3. **Panel** (`AxCard`), max width 440, full width minus 16 px each side when
   narrower:
   - Title "Choose a server" (`typo.title`).
   - Text "Pick the server you want to work on." (`textMuted`).
   - One row per server, in `registry.profiles` order:
     - leading `Icons.dns_outlined` in an accent tile
     - name (IBM Plex Mono)
     - `host` below it (muted, mono)
     - trailing, for the **active** server: `StatusBadge`
       - `reachable == true` → "Connected" (ok)
       - `reachable == false` → "Not connected" (error)
       - `null` → "Last used" (info, clock icon)
     - trailing, for other servers: `Icons.chevron_right`.
   - Button "Add a server" (ghost, `Icons.add`).
4. Footer: "Archangel OS <version>" (small, muted, from `app_version.dart`).

The wordmark sits at the top, the footer at the bottom, and the clock and
panel stay centred between them. When it doesn't fit (short windows,
landscape phones), the whole column scrolls. Must not overflow at 390×844,
1400×900, 1180×820 or 720×480.

## Behaviour

### Picking a server

- While a row is busy, every row and "Add a server" are disabled.
- Tapping the **active** server:
  1. The row shows "Connecting…" (spinner, info).
  2. `checkReachable(timeout: 5 s)`.
  3. If `reachable == true` → unlock.
  4. Otherwise → the error state.
- Tapping **another** server:
  1. The row shows "Connecting…".
  2. `switchToServer(...)`.
  3. Then `checkReachable(timeout: 5 s)` → unlock, or the error state.
  4. If `switchToServer` throws → the error state on that row (the previous
     server stays active, as the engine already does).
- **Error state** (under the row, error colour, `role: alert` semantics):
  "Couldn't reach **<name>**. Check that the server is switched on, then try
  again." plus a small ghost button **"Open anyway"**, which unlocks. The row's
  badge shows "Not reachable" (error). Tapping the row again retries. Only one
  row shows an error at a time.
  "Open anyway" matters: a user whose tunnel is off must still be able to
  reach Settings to fix it.
- **Unlocking**: the lock screen fades out (300 ms, opacity plus scale
  1.0 → 1.03). With reduce motion on, it just disappears.

### Add a server

`openAddServer(context)`. If the user finishes setup (a new server is active
when the route pops), unlock. If they cancel, stay on the lock screen.

### Locking

All of these call `AppState.lock()`:

| Where | What |
|---|---|
| Desktop top bar (`_TopBar`), before the clock | Icon button `Icons.lock_outline`, tooltip "Lock screen" |
| Archangel system menu (`_ArchangelSystemMenu`), after "Switch Server…" | Item "Lock Screen", trailing "⇧⌘L" on macOS |
| Desktop right-click menu, at the end after a divider | "Lock screen" |
| Simple layout sidebar (`sidebar.dart`), footer | "Lock screen" (icon only when not extended) |
| Phone More page (`more_page.dart`), last row | "Lock screen", subtitle "Go back to choosing a server" |
| Command palette | Item "Lock screen", sub "Go back to choosing a server" |
| Keyboard | ⇧⌘L on macOS, Ctrl+Shift+L elsewhere (`CallbackShortcuts` in the shell) |

On lock, close the palette, the notification panel, the launcher and any open
menu. Pushed routes and dialogs stay where they are (the overlay covers them).

### While locked

- Polling stops: call `_syncPolling` with no visible sections and
  `widget: false`. It starts again on unlock. The tunnel and terminal sessions
  are left alone.
- Hotkeys do nothing (`onSummon`, `onQuickTerminal`, `onSwitchServer`), and
  so do the palette shortcut (⌘K / Ctrl+K) and the lock shortcut. F11
  (full screen) still works.
- Keyboard:
  - Tab / Shift+Tab and ↑/↓ move between rows.
  - Enter or Space picks the focused row.
  - Focus starts on the active server's row.
  - Esc does nothing.
- Back (Android) does nothing (no leaving the lock screen by Back).
- Closing the window still asks "Quit Archangel OS?" as today.

### Setting

Settings → Appearance, after "Start-up sound": row **"Start with the lock
screen"**, subtitle "Choose a server each time Archangel opens. Turn off to
go straight to your last server." `Switch` with key
`ValueKey('settings-lock-on-start')`.

## Words

All text is above. Don't use "locked", "secure" or "protected" anywhere on
the lock screen itself.

## Keys for tests

- `ValueKey('lock-screen')`: the overlay root
- `ValueKey('lock-server-<id>')`: each row
- `ValueKey('lock-open-anyway')`
- `ValueKey('lock-add-server')`
- `ValueKey('settings-lock-on-start')`

## Tests (`test/ui/lock_screen_test.dart`)

1. Starts locked when `lockOnStart` is true, and not when false.
2. Tapping the active server with a reachable fake → unlocks; the shell is
   then hit-testable.
3. Tapping another server → `switchToServer` runs and the registry's active
   id changes → unlocks.
4. Not reachable → the error text shows, and the screen stays locked.
   "Open anyway" unlocks.
5. `switchToServer` throws → the error shows, and the previous server is still
   active.
6. ⇧⌘L / Ctrl+Shift+L locks. The system menu item locks (Desktop layout). The
   More row locks (phone, 390×844).
7. While locked, ⌘K does not open the palette.
8. While locked, `MonitoringService` is inactive; after unlock it is active
   again (Home visible).
9. The setting toggles and is saved (use `tester.runAsync` for the store).
10. No overflow at 390×844, 720×480 and 1400×900, with 1 and with 8 servers.

Use `pumpAppShell` from `test/test_utils.dart` and fake
`ArchangeldConnection` / `ServerRegistry` the way the existing shell and
registry tests do.

## Out of scope

- Passwords, Touch ID, auto-lock after idle time, user accounts (all later,
  with the real OS).
- Status for servers other than the active one.
- Changes to the server sheet / `ServerSwitcher`, which stay as they are.
