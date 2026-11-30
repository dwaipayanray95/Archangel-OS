# Archangel app platform (draft)

How apps work in Archangel OS, and the rules third-party apps will follow.
**Nothing here is built yet.** This is the agreed direction for Phase 2 and
Phase 4 in `docs/os/ROADMAP.md`. Details may change before they are built.

## Three kinds of app

To the user they all look the same: an icon in the launcher, a window,
"Remove" in the store. They differ only in where they run.

| Kind | Runs where | Made with | Who makes it | Examples |
|---|---|---|---|---|
| **Built-in** | Inside Archangel | Dart / Flutter, compiled into the app | Us | Files, Terminal, Settings, Text editor, PDF viewer, Music |
| **Web app** (`.axapp`) | In a sandboxed web view in an Archangel window, on the device | HTML, CSS, JavaScript/TypeScript, any web framework; WebAssembly for heavy work (Rust, C++, Go) | Anyone, through the store | Notes, calculator, a photo editor |
| **Server app** | In Docker on the user's VPS; its web page shows in an Archangel window | Existing open-source projects | Existing projects; we write the store entry | Word processor (OnlyOffice / Collabora), photos (Immich), Nextcloud |

Why not downloadable Dart or `.apk`? Flutter can't load new Dart code after
the app is built, and `.apk` only runs on Android. Web apps run unchanged on
macOS, Linux and Android.

## Is it fast enough?

- **Word processors**: yes. Google Docs, Office on the web and OnlyOffice are
  all web apps. For Archangel, the word processor is a **server app**
  (OnlyOffice or Collabora), so the device does little work.
- **Photo editing**: yes for normal editing. Photopea and Figma show what web
  apps can do with **WebAssembly + WebGL/WebGPU**. Very heavy work (RAW
  batches, AI filters) belongs on the server.
- **Costs to know about**:
  - Each open web app uses its own memory (about 50–150 MB).
  - The first start is slower than a built-in app.
  - On Linux the web engine (WebKitGTK) is slower than on macOS.
  - Built-in apps stay the fastest; keep the everyday ones built in.

## The `.axapp` package (draft)

A zip file with the `.axapp` extension:

```
manifest.json
icon.png         512×512
index.html       entry point
...              the app's other files
```

`manifest.json`:

```json
{
  "id": "com.example.notes",
  "name": "Notes",
  "version": "1.2.0",
  "minArchangel": "0.9.0",
  "entry": "index.html",
  "icon": "icon.png",
  "permissions": ["files.read:documents", "files.write:documents", "notifications"],
  "window": { "width": 900, "height": 640, "minWidth": 340, "minHeight": 260 }
}
```

## Permissions (draft)

Apps get **nothing by default**. Each permission is asked for in the
manifest, shown to the user in plain words when installing, and can be turned
off later in Settings → Apps.

| Permission | What the user sees | Notes |
|---|---|---|
| `files.read:<folder>` / `files.write:<folder>` | "See / change files in **Documents** on your server" | Only that folder. No "all files". |
| `files.pick` | (no install prompt) | The user picks one file in a dialog each time. Safest option, so prefer it. |
| `network:<host>` | "Connect to **api.example.com**" | Exact hosts only. With no network permission, an app can't reach the internet. |
| `notifications` | "Show notifications" | |
| `clipboard.write` | "Copy to your clipboard" | Reading the clipboard is never allowed. |
| `server.stats` | "See your server's health" | Read-only. |
| `server.apps` | "Start and stop your server apps" | Asks again each time. |
| `terminal` | Not available to web apps. | |
| `admin` | Not available to web apps. | |

Rules:
- Permissions are checked in the **Dart bridge** on every call, not trusted
  from the app.
- An app sees only its own storage. It never sees other apps, tokens, SSH
  keys or WireGuard keys.
- Content Security Policy: no remote scripts. Everything the app runs is
  inside the package.

## The bridge (draft)

Web apps talk to Archangel only through `window.archangel`, which uses
promises:

```js
const text = await archangel.files.read('documents/todo.md');
await archangel.files.write('documents/todo.md', text + '\n- milk');
await archangel.notifications.show({ title: 'Saved' });
const theme = archangel.theme;   // 'light' | 'dark', accent colour
archangel.on('themechange', t => ...);
```

On the Dart side, one `AppBridge` service receives each call, checks the
permission, and calls the existing services (`FilesService` etc.).

## Rules for app makers (to become the developer guide)

1. It must work at 340×260 (the smallest window) and on a phone.
2. Follow the light/dark theme (`archangel.theme`). Use the Halo look kit
   (CSS file, to be published).
3. Write in plain language, like the rest of Archangel (see
   `docs/design/DESIGN.md` "Words").
4. Ask only for the permissions you need. Prefer `files.pick` over folder
   access.
5. Everything ships inside the package: no remote code, no trackers.
6. Updates are new versions in the store. Asking for new permissions means
   asking the user again.

## The store (later)

- **Catalog**: a JSON file (on GitHub releases or our server) listing apps,
  versions, download URLs and SHA-256 checksums.
- **Install**: download, check the checksum, show the permissions, unzip into
  the app's own folder, add it to the launcher.
- **Server apps**: the store entry is a Docker image plus settings. Installing
  one uses the existing Apps flow on the VPS, then adds a launcher icon that
  opens its private address in an Archangel window.
- **Later still**: signed packages, reviews, paid apps.
