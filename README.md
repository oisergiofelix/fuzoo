<p align="center">
  <img src="docs/og.png" alt="fuzoo — their time, one less thing to work out" width="640">
</p>

<p align="center">
  <b>Their time. One less thing to work out.</b><br>
  <a href="https://oisergiofelix.github.io/fuzoo/">Website</a> ·
  <a href="https://oisergiofelix.github.io/fuzoo/roadmap.html">Roadmap</a> ·
  <a href="https://github.com/oisergiofelix/fuzoo/releases/latest/download/fuzoo.dmg">Download for macOS</a> ·
  <a href="README.pt-BR.md">Português</a>
</p>

<p align="center">
  <img alt="macOS 13+" src="https://img.shields.io/badge/macOS-13%2B-1a1a1a">
  <img alt="Apple Silicon" src="https://img.shields.io/badge/Apple%20Silicon-arm64-1a1a1a">
  <img alt="License MIT" src="https://img.shields.io/badge/license-MIT-ff5a1f">
</p>

---

## One less calculation in your day

Your work already asks enough of you. Figuring out the time for a colleague, a client, or another team does not need to be another calculation in your head.

**fuzoo** keeps their time in your Mac menu bar. A glance replaces the mental math for the current time, without opening another tab or interrupting your work.

```text
CG 16:16  SP 17:16
```

- **Before you message:** see their local time.
- **When checking an invitation or a rescheduled meeting:** keep current times side by side as a reference.
- **Across teams:** add time zones and label them with cities, people, or teams.

It starts with Campo Grande and São Paulo. Change cities, add clocks, and rename labels from the menu. Clocks share one menu-bar item. Local date and open at login are optional. The interface follows your system language: English or Portuguese.

## Why it exists

I work remotely from Campo Grande, one hour behind São Paulo. Every invitation, deadline, and “talk at 3?” made me repeat the same calculation. When a meeting moved, I had to check it all again.

I wanted the times in sight and a process so small I could forget it was running. That became fuzoo: easy on the Mac, and one less calculation in the day.

## Local, open, and built to stay small

The clocks work offline, without an account. Time zones and daylight saving follow macOS rules. The core needs no Accessibility or Screen Recording permission. The source is open under the MIT license.

Mac monitoring and AI usage limits are optional extras, off by default and shown in separate items. The AI integration queries provider services and may request Keychain authorization; see the details below.

## What comes next

The focus is making it easier to coordinate and reschedule: **check a future time, copy times together, and flag changes in the difference between time zones**. Signed and notarized releases are also a priority.

These features are planned and not available yet. [See the public roadmap](https://oisergiofelix.github.io/fuzoo/roadmap.html) for priorities and shipped features.

## How small

Memory, CPU, and installed-size figures below are development observations with optional features off. The download size refers to public release v0.5.1; the local development build and the published release differ. Optional features have a cost only while enabled.

| | fuzoo |
|---|---|
| Memory (`phys_footprint`) | **~8 MB observed** |
| CPU while idle | **0.0% observed** with the monitor off |
| Release download | **~195 KB** (`.dmg`, v0.5.1), Apple Silicon |
| Installed app (local development build) | **~98 KB**, helper and icon included |
| Dependencies | **none** |
| Source | Native Objective-C / AppKit, no third-party dependencies |

The memory and CPU figures are observations from the development Mac with the date enabled, the optional monitor off, and fuzoo idle. A small comparison with the same clock written in plain C, calling the Objective-C runtime by hand, used slightly more memory. Most of the footprint comes from AppKit and the WindowServer connection; fuzoo's own code is only a few kilobytes.

### What keeps it tiny

- **One wake-up per minute.** A wall-clock timer fires exactly when the minute turns, and stays correct across sleep and wake. A 1-second tolerance lets macOS batch it with other work.
- **No date formatters.** The time is plain arithmetic on the zone's UTC offset.
- **Real time zones.** IANA identifiers (`America/Campo_Grande`), so daylight saving and rule changes come from macOS itself.
- **A lazy menu.** It's built only when you click.
- **An optional Mac monitor.** When off, it has no status item, timer, or memory-pressure source. When on, it samples the whole system every 30 seconds — never processes individually. Text stays native to the menu bar; color is only a semantic accent in the bars or status dot.
- **A shaved binary.** Apple Silicon only, signature padding and unused symbol tables removed, segments packed to the page, interface text stored as UTF-8, and a 4 KB icon drawn from the brand palette. `make check` reports the headroom to each page boundary.
- **Native UI.** AppKit, without an embedded browser. The optional AI helper runs briefly for each refresh, then exits.

## Install

1. [Download `fuzoo.dmg`](https://github.com/oisergiofelix/fuzoo/releases/latest/download/fuzoo.dmg) and drag **fuzoo** into **Applications**.
2. fuzoo isn't notarized by Apple (yet), so the first launch is blocked. Allow it in one of two ways:
   - **System Settings → Privacy & Security** → scroll down → **Open Anyway**, or
   - in Terminal:
     ```bash
     xattr -dr com.apple.quarantine /Applications/fuzoo.app
     ```
3. Click the clock → **Open at login**.
4. **Tip:** your Mac's own clock already shows your local time. To avoid seeing it twice, set it to analog: **System Settings → Control Center → Clock → Clock Options → Analog**. fuzoo then becomes the only digital time in your menu bar.

macOS controls the order of menu-bar items. To place fuzoo where you prefer, hold **⌘** and drag it; macOS remembers the position.

Prefer to build it yourself? You only need the Command Line Tools (`xcode-select --install`):

```bash
git clone https://github.com/oisergiofelix/fuzoo && cd fuzoo && make install
```

### Signing and updates

Local builds are ad-hoc signed and may need a new Keychain confirmation when the
helper binary changes. Production distribution will use one **Developer ID
Application** certificate, hardened runtime, signing for every nested executable,
and Apple notarization. That stable identity — not a code trick — is what lets
Keychain recognize the helper across updates. `make production-check
SIGN_IDENTITY="Developer ID Application: …"` prevents an accidental ad-hoc
distribution.

## Use

Click the clock in the menu bar:

- **Each clock** → pick a city, choose **Other time zone…** (any IANA zone), **Rename label…**, or **Remove**
- **Add clock**
- **Show date** → Off or Short. The menu always shows the full local date.
- **Mac monitor** → optionally show a separate health item: `Mac ok · ▁▂▁▃▂▁`. It samples only while visible; its own menu shows CPU, approximate memory, and memory pressure.
- **Open at login**
- **Public roadmap**

The interface follows your system language (English or Portuguese).

Prefer the terminal? Edit the clocks directly, then relaunch:

```bash
defaults write io.github.oisergiofelix.fuzoo clocks -array \
  '{label=CG;tz="America/Campo_Grande";}' '{label=SP;tz="America/Sao_Paulo";}'
```

## AI usage limits

Choose **Connect AI usage limits…**, then select Codex, Claude, or both. It adds a
separate item with local app icons and numbers, such as `[Codex] 92 : [Claude] 81`: **remaining in the current
session**. Names appear when icons are unavailable. Click for information blocks with weekly balances, reset time, and reading age.

The connection is explained before its first query. It uses only the existing
Codex login and/or Claude session, without asking you to copy tokens manually.
**Connect or repair Claude…** handles a needed macOS Keychain authorization.
No Accessibility permission is required. Each provider is queried at most once a
minute; failures or service pauses slow future retries. Unavailable, expired, or
stale balances appear as `—`. The usage endpoints are internal and can change.

On a new installation: enable the item, select providers, and verify the first
balance. If Claude is unavailable, use **Connect or repair Claude…**, allow the
Keychain prompt, and close the confirmation. The app verifies a silent read before
calling the session usable.

## Develop

```bash
make run       # build and open
make release   # build/fuzoo.dmg + build/fuzoo.zip
make brand     # regenerate icon and images from tools/brand.m
make clean
```

Pushing a `v*` tag builds and publishes a release via GitHub Actions.

Contributions are welcome. One rule: **fuzoo must not get heavier.** If a feature costs memory or wake-ups while the menu is closed, it probably doesn't belong here.

## License

[MIT](LICENSE) © Sérgio Felix
