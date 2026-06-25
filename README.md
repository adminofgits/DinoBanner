# DinoBanner

A macOS menu-bar app that pops a dinosaur with a speech bubble onto your screen
before (and optionally at the start of) your Google Calendar meetings. It's a
glorified, harder-to-ignore meeting reminder — because a dino blocking your
screen is harder to dismiss than a notification banner.

![dino](Sources/DinoBanner/dino_notice.png)

## How it works

- Runs as a menu-bar agent (`LSUIElement`, no Dock icon).
- Every 30 seconds it polls your calendar by shelling out to the
  [`gws`](https://github.com/googleworkspace/cli) CLI (`gws calendar events list`)
  for events in the next two hours.
- When an event crosses your configured lead time (default 5 min before start),
  it draws the dino + speech bubble with the meeting title.
- Each event fires once; fired event IDs are tracked in
  `~/Library/Application Support/DinoBanner/shown.json` so a restart won't
  re-nag you.

## Quickstart

DinoBanner reads your calendar through the
[`gws`](https://github.com/googleworkspace/cli) CLI, so **`gws` must be installed
and authenticated first** — otherwise the dino runs but never finds any meetings
(you'll just see "Next: (none in next 2h)" forever).

1. **Install `gws`** — follow the instructions at
   <https://github.com/googleworkspace/cli>. DinoBanner looks for it at
   `/opt/homebrew/bin/gws` by default. If yours is elsewhere — check with
   `which gws` — point DinoBanner at it via the `gwsPath` config key (see
   [Configuration](#configuration)). For example, a custom Homebrew prefix puts
   it at `~/.homebrew/bin/gws`.
2. **Authenticate it** against your Google account (per the `gws` docs).
3. **Verify it returns events** — this must print JSON, not an error:

   ```sh
   gws calendar events list --params '{"calendarId":"primary","maxResults":1}' --format json
   ```

4. **Run DinoBanner** from the terminal (no install needed):

   ```sh
   swift run DinoBanner
   ```

   Look for the dino in your menu bar. If step 3 didn't return events, fix that
   first — DinoBanner can't remind you about meetings it can't see.

> Troubleshooting: if the dino is in your menu bar but never fires, check the
> log for a `gws launch failed` / `gws exited` line:
> `./dino-config.sh logs` (or `log show --predicate 'process == "DinoBanner"' --last 10m`).
> `The file "gws" doesn't exist` there means `gws` isn't installed at the
> expected path — go back to step 1.

## Requirements

- macOS 12+
- Swift toolchain (`swift build`) — Xcode or Command Line Tools
- [`gws`](https://github.com/googleworkspace/cli) installed and authenticated
  against your Google account. DinoBanner checks `/opt/homebrew/bin/gws` by
  default and otherwise tries to locate it on your login-shell `PATH`; set the
  `gwsPath` config key to pin a specific binary (see Quickstart)

## Run it from the command line (no install)

This is a Swift Package Manager executable, so you don't need to build the
`.app` bundle at all — you can run it straight from the terminal:

```sh
swift run DinoBanner            # build (if needed) + run the menu-bar agent
```

Or build once and run the compiled binary directly:

```sh
swift build -c release
./.build/release/DinoBanner     # the release binary
# debug builds land at ./.build/debug/DinoBanner
```

With no arguments it boots straight into the menu-bar agent — the same thing the
installed `.app` does. It's a long-lived process (polls every 30s), so background
it if you want your shell back: `swift run DinoBanner &`. The command-line flags
below work either way, e.g. `swift run DinoBanner --test`.

## Install (optional, for a Spotlight-launchable app)

```sh
./install.sh
```

This builds a release binary, assembles `~/Applications/DinoBanner.app`
(icon, Info.plist, code-signed ad-hoc), and removes any legacy launchd agent
from older installs. Launch it from Spotlight (type "DinoBanner") or:

```sh
open ~/Applications/DinoBanner.app
```

Look for the dino in your menu bar.

## Configuration

Click the menu-bar dino to access all settings:

| Menu item | What it does |
|---|---|
| **Next: …** | Shows the soonest upcoming event (next 2h) |
| **Notify before meeting** | Lead time before start (minutes) |
| **Also notify at meeting start** | Fire a second time when the meeting begins |
| **Chaos mode at start** | At start, bounce the dino across all screens (requires "notify at start") |
| **Test popup** / **Test chaos mode** | Trigger either effect once with sample text |
| **Set dino position…** | Drag the dino where you want it; double-click to save |
| **Adjust speech bubble…** | Reposition the text rectangle inside the image |
| **Choose notice image… / speech-bubble image…** | Swap in custom artwork |
| **Reset images to default** | Restore bundled images |
| **Identify screens** | Flash a label on every display for 8s |
| **Set gws path…** | Point DinoBanner at the `gws` binary (find yours with `which gws`) |
| **Reveal config in Finder** | Open the config directory |
| **Quit** | Exit |

Config is persisted to
`~/Library/Application Support/DinoBanner/config.json`. Most keys are written for
you by the menu items above, but you can also edit the file directly (quit
DinoBanner first, or it may overwrite your changes on the next save). Recognized
keys:

| Key | Type | Default | Meaning |
|---|---|---|---|
| `leadMin` | number | `5` | Minutes before a meeting to fire |
| `notifyAtStart` | bool | `false` | Also fire at meeting start |
| `chaosAtStart` | bool | `false` | Bounce across screens at start |
| `gwsPath` | string | `/opt/homebrew/bin/gws` | Absolute path to the `gws` binary; set via **Set gws path…** in the menu, or here, if `gws` isn't at the default (e.g. a custom Homebrew prefix) |
| `noticeImagePath` | string | bundled | Override the dino+bubble image |
| `emptyImagePath` | string | bundled | Override the empty-bubble image |
| `screenIndex` / `screenName` | int / string | auto | Which display to show the dino on |
| `posX` / `posY` | number | auto | Saved dino window position (set via **Set dino position…**) |
| `bubbleX` / `bubbleY` / `bubbleW` / `bubbleH` | number | built-in | Speech-bubble rectangle in image pixels (set via **Adjust speech bubble…**) |

## CLI / helper

`dino-config.sh` wraps the app's command-line flags. It works whether or not
you've installed the `.app` — it uses the installed binary if present, otherwise
a built `./.build` binary, otherwise `swift run`:

```sh
./dino-config.sh test           # trigger popup once
./dino-config.sh pick-position  # reposition the dino
./dino-config.sh pick-bubble    # adjust the speech-bubble rect
./dino-config.sh list-screens   # list displays
./dino-config.sh identify       # flash labels on each screen
./dino-config.sh logs           # show the last 10 minutes of log output
```

The app binary itself accepts `--test`, `--test-chaos`, `--pick-position`,
`--pick-bubble`, `--list-screens`, `--identify-screens`, and
`--set-screen <index|name>`.

## Development

```sh
swift build                 # debug build
swift build -c release       # release build (what install.sh uses)
```

Source is a single file: `Sources/DinoBanner/main.swift`.

### Notes for the next person

- `fetchEvents()` runs `gws` on a background queue with a 20s timeout, and
  hops back to the main thread only to update UI — a stalled `gws` won't
  freeze the menu bar.
- Locating `gws` is more involved than it looks, because GUI-launched apps get
  a minimal `PATH` (`/usr/bin:/bin:/usr/sbin:/sbin`) with no Homebrew. Two
  pieces handle this (see `resolveGwsPath` / `gwsEnvironment` in `main.swift`):
  1. **Which binary**: the `gwsPath` config key if set and executable, else the
     `/opt/homebrew/bin/gws` default, else auto-discovered by asking your login
     shell to `which gws`.
  2. **What `PATH` it runs with**: `gws` ships in two forms — a native binary
     (PATH-independent) *or* a `#!/usr/bin/env node` script whose shebang
     resolves `node` via `PATH` at launch. So we hand the subprocess a real
     `PATH`: `dirname(gwsPath)` + the resolved login-shell `PATH` (cached once
     in `loginShellPath`). Harmless for the native form, essential for the
     node-script form.
- If you see "(none in next 2h)" while events exist, check
  `log show --predicate 'process == "DinoBanner"' --last 10m` for the
  `gws launch failed` / `gws exited …` / `located gws via PATH` lines.
- The poll timer is registered in `.common` run-loop mode and the app
  re-ticks on `NSWorkspace.didWakeNotification`, so sleep/wake doesn't strand
  the polling loop.
