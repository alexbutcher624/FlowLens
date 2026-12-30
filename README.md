# FlowLens 2.9.2

A native iOS HTTP/HTTPS interception toolkit — Proxyman, ProxyPin, HTTPBot and Burp Repeater energy in one offline app. Swift + SwiftUI, one local SQLite database, nothing ever leaves the device.

## Install the root certificate (2.9.2)

1. Open **Settings → Root Certificate** (or tap **Install** on the Traffic orb) and tap **Install certificate profile**. A browser opens *inside* FlowLens — the app stays in the foreground, so the profile download never fails.
2. iOS asks *“This website is trying to download a configuration profile”* — tap **Allow**.
3. Open **Settings → Profile Downloaded → Install** (passcode → Install → Done).
4. Open **Settings → General → About → Certificate Trust Settings** and switch on **FlowLens Root CA**. Back in FlowLens the trust ring turns green automatically.

Fallbacks on the same screen: **Save to Files** (install the `.mobileconfig` from the Files app), **Setup page**, and **Safari app** (system Safari). The Wi-Fi proxy profile uses the same in-app browser, so the capture proxy keeps running while you install it.

## Feature overview

**Capture & inspect**
- Local HTTP/HTTPS proxy (manual proxy mode) with MITM decryption via an on-device RSA-2048 root CA
- Live capture orb on the home screen with animated pulse rings, live counters (requests, hosts, average latency, data)
- Beautiful flow list with timeline/host grouping, status bars, swipe-friendly layout
- Inspector tabs: Overview, Headers, Body, Cookies, Timing, Raw — pretty print + syntax highlighting for JSON, XML, HTML, form data and GraphQL, JSON tree view
- WebSocket frames, HAR import/export, pin & notes, search + filters (method, status class, host, source, regex, headers/body)
- Insights: latency, error rate, throughput, top hosts/paths, per-status charts

**Debugging tools**
- Intercept / Breakpoint: pause a live request or response, edit it, continue or drop (1-tap breakpoint rules from any flow's long-press menu)
- Map Local mocks (inline or local file), Block List, Rewrite rules, SSL Proxying scope with exclusions, No-Caching option
- JavaScript scripting engine with snippets for request/response transforms
- Network conditions simulation (latency, bandwidth throttle)

**Burp-inspired tools**
- Repeater — edit and resend any captured request unlimited times with response history
- Intruder — `§payload§` positions, payload lists, throttling and a result table
- Decoder — Base64, URL, Hex, JWT, HTML, gzip, JSON tools
- Comparer — side-by-side diff between two flows
- Site Map — host/path tree of everything captured

**HTTPBot-style API client**
- Full request composer: all methods, headers, body modes (JSON, raw, form, GraphQL), auth helper
- Environments with `{{variables}}`, collections, saved requests
- GraphQL query + variables
- cURL import/export, Siri Shortcuts intents

**2.9 highlights — certificate onboarding & system-wide routing**
- **One-tap root CA install**: FlowLens runs a tiny loopback-only helper server (`127.0.0.1:8899`) that serves the `.mobileconfig` directly, so the iOS install prompt appears even when the capture proxy is stopped. Tap *Install* → Safari asks to download the profile → Settings → Profile Downloaded → Install → enable full trust.
- **Live trust verification**: FlowLens tests the installed root against iOS's own TLS trust evaluation and turns the shield green when full trust is actually on.
- **One-tap Wi-Fi proxy profile**: generates a `com.apple.wifi.managed` profile for the current Wi-Fi network that points its HTTP proxy at `127.0.0.1:<port>`. Install it and *every other app on the device* that honours the system proxy flows through FlowLens — no manual settings. (Location permission is used only to read the Wi-Fi name.)
- **First-run onboarding** with interactive install / verify / route steps.
- **Redesigned UI**: aurora background, dark glass capture hero with animated orb, neumorphic flow cards, animated setup checklist, numeric counters, haptics, and full light/dark support.
- Face ID lock, local SQLite storage, no telemetry.

## Build

Requirements: macOS with Xcode 15+, [XcodeGen](https://github.com/yonaskolb/XcodeGen).

```bash
brew install xcodegen
xcodegen generate
open FlowLens.xcodeproj   # set your team, or build unsigned:
xcodebuild -project FlowLens.xcodeproj -scheme FlowLens -configuration Release \
  -sdk iphoneos -derivedDataPath build CODE_SIGNING_ALLOWED=NO build
```

CI (GitHub Actions, `.github/workflows/build.yml`) builds the unsigned IPA on every push to `main` and attaches it to a release tagged `v2.9.0-build.<run>`.

Package the app manually:

```bash
mkdir -p Payload && cp -R build/Build/Products/Release-iphoneos/FlowLens.app Payload/
zip -qry FlowLens-unsigned.ipa Payload
```

## Sideloading

The unsigned IPA works with any common sideloader:

- **eSign** — import the IPA, pick any signing certificate (free or enterprise), install.
- **SideStore / AltStore** — add the IPA as a source/app, sign with your Apple ID, install.
- **Sideloadly** — drag the IPA in, sign with a free Apple ID, install.
- **TrollStore** — install the IPA directly (permanently signed, no 7-day expiry).
- **Free public / enterprise certificates** — sign the IPA with your certificate tool, install, then trust the developer certificate in Settings → General → VPN & Device Management if prompted.

No special entitlements are needed: certificate installation and traffic capture both work with a plain free Apple ID signature or any public certificate.

## Trust the certificate & start capturing

1. Open FlowLens → the onboarding (or **Certificates** in Settings).
2. Tap **Install Root CA profile**. Safari opens the local setup server and asks to allow a profile download.
3. Settings → **Profile Downloaded** → Install → enter passcode → Install.
4. Settings → General → About → **Certificate Trust Settings** → switch ON **FlowLens Root CA**.
5. Back in FlowLens tap **Verify trust** — the shield turns green.
6. Start the capture orb, then route traffic:
   - **One-tap:** Certificates / Route Traffic → **Create Wi-Fi proxy profile** → allow → install profile. This sets the current Wi-Fi network's proxy to `127.0.0.1:8888`.
   - **Manual:** Settings → Wi-Fi → ⓘ → Configure Proxy → Manual → Server `127.0.0.1`, Port `8888`, Authentication off.
7. Open any other app (or Safari) — its requests appear in FlowLens. Long-press a flow for Repeater, Breakpoint, Block, Map or cURL. Intercept edits appear as a live sheet when a breakpoint rule matches.

To remove the Wi-Fi proxy profile: Settings → General → VPN & Device Management → *FlowLens Wi-Fi Proxy* → Remove Profile.

## Tips & troubleshooting

- **Profile download doesn't appear:** keep FlowLens open while Safari downloads; the profile is served by the in-app helper server on `127.0.0.1:8899`. If Safari was already open, close it and tap Install again.
- **HTTPS shows as CONNECT / nothing decrypted:** the certificate isn't trusted yet (run Verify trust), or the host is excluded in SSL Proxying scope, or the app uses certificate pinning — add its host to exclusions so it passes through untouched.
- **Some apps ignore the Wi-Fi proxy:** apps that use raw sockets or VPN overlays bypass system proxies; that's a platform limit without a Network Extension entitlement.
- **Stopping capture:** tap the orb. Proxy settings stay pointed at 127.0.0.1 — clear them in Wi-Fi settings or remove the profile if you want normal traffic back.

Use FlowLens only on devices and networks you own or are authorized to test.
