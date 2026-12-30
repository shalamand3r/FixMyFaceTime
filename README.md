# FixMyFaceTime 📞
### Fix Group FaceTime, SharePlay, and Live Captions on iOS 17.x

FixMyFaceTime is a minimal rootless tweak that restores **Group FaceTime**, **SharePlay**, and **Live Captions** on iOS 17.x *(tested on iOS 17.0)* by bumping a single HTTP header (`x-protocol-version`) during IDS registration.

---

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="FixMyFaceTimeIconDark.webp">
    <img src="FixMyFaceTimeIconLight.webp" width="280" alt="FixMyFaceTime icon" style="border-radius: 18px;">
  </picture>
</p>

---

## Compatibility

Supports **rootless jailbreaks** on iOS 17.x. Tested on **iOS 17.0 with Dopamine**; iOS 17.0.1+ is untested.

> **NathanLR and RootHide Bootstrap:** not supported. They can't load tweaks into `identityservicesd`, so the package refuses to install on them.

| Service | Status |
| --- | --- |
| Group FaceTime (outgoing & incoming) | Fixed |
| SharePlay | Fixed |
| Live Captions | Fixed |
| FaceTime Handoff | Fixed |
| 1-on-1 FaceTime / iMessage | Untouched |

Download from **[Releases](https://github.com/shalamand3r/FixMyFaceTime/releases)** or **[Add my Sileo Repo](https://shalamand3r.github.io)**

---

## Install & Revert

1. Install `FixMyFaceTime`. It automatically restarts `identityservicesd` (if it still doesn't activate, do a **userspace reboot**; a regular respring only restarts SpringBoard).
2. **Important:** Open **Settings → FaceTime**, turn it **off** for 5 seconds, and turn it back **on**. If it still doesn't work, sign out of FaceTime and sign back in.

Installing alone doesn't update Apple's cached registration. Toggling FaceTime makes `identityservicesd` send a fresh `id-register` request with `x-protocol-version: 1850`.

**To revert:** Uninstall (which restarts `identityservicesd` automatically), then toggle **Settings → FaceTime** off for 5 seconds and back on to re-register with `1700`.

---

## How it works

Apple's IDS server still accepts `id-register` from iOS 17.0 (`x-protocol-version: 1700`, `status=0`), but Group FaceTime (`com.apple.private.alloy.facetime.multi`) lookups come back empty (`0/N`, `IDSPeerIDManagerErrorDomain Code=3`).

Turns out iOS 17.0 still speaks the full Group FaceTime and SharePlay protocol just fine. Apple's backend just filters out registrations with the older `x-protocol-version` header:

- Changing `x-protocol-version` on `id-query` alone did nothing.
- `os-version`, `software-version`, `User-Agent`, `supports-ssrc`, BAA headers, keys, and certs all stay native.
- Changing **only** `x-protocol-version` on `IDSRegistrationMessage` to `1850` gets `facetime.multi` lookups, group calls, SharePlay, and Handoff working again.

### Why `1850`?

I didn't bisect the exact cutoff between `1701` and `1850`. `1850` is what iOS 18.5 sends and it works, so that's what it uses. You can change `kFMTTargetProtocolVersion` in [Tweak.xm](Tweak.xm) if you build from source.

### What it touches

- Injects only into `identityservicesd` ([FixMyFaceTime.plist](FixMyFaceTime.plist))
- Hooks `-[IDSRegistrationMessage additionalMessageHeaders]` (checks iOS 17, `@16@0:8` encoding, and `isKindOfClass:`)
- Only bumps `x-protocol-version` when `0 < version < 1850` (keeps `NSString`/`NSNumber` type)
- No logging, no file writes, no extra frameworks

---

## Build

```sh
THEOS="$HOME/theos" gmake clean package FINALPACKAGE=1
```

---

<p align="center">
  <a href="https://github.com/shalamand3r/FixMyFaceTime/releases"><img src="https://img.shields.io/github/downloads/shalamand3r/FixMyFaceTime/total?style=plastic&logo=github&label=Downloads&color=30ccb2"></a>
  <a href="https://ko-fi.com/shalamand3r"><img src="https://img.shields.io/badge/Support%20me-ff5e5b?style=plastic&logo=kofi&labelColor=555" alt="Support me on Ko-fi"></a>
</p>
