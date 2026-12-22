# FixMyFaceTime 📞
### Fix Group FaceTime and SharePlay on iOS 17.0+

FixMyFaceTime is a minimal rootless tweak that restores **Group FaceTime** and **SharePlay** on iOS 17.0+ *(tested on iOS 17.0)* by bumping a single HTTP header (`x-protocol-version`) during IDS registration.

---

## Compatibility

FixMyFaceTime builds for `arm64` and `arm64e` and supports **rootless jailbreaks** (ElleKit or MobileSubstrate). The tweak activates on iOS 17 (`majorVersion == 17`); **iOS 17.0 on Dopamine** is the version tested and confirmed working (iOS 17.0.1+ is untested, and iOS 18+ is untouched).

| Service | Status on iOS 17.0 |
| --- | --- |
| Outgoing & incoming Group FaceTime | Fixed |
| SharePlay | Fixed |
| FaceTime Handoff (switch calls between devices) | Fixed |
| 1-on-1 FaceTime / iMessage | Untouched |

Download the latest version from **[Releases](https://github.com/shalamand3r/FixMyFaceTime/releases)** or **[Add my Sileo Repo](https://shalamand3r.github.io)**

---

## Install or remove

1. Install `FixMyFaceTime` from your package manager (or `dpkg -i com.shalamand3r.fixmyfacetime_1.0.0_iphoneos-arm64.deb`).
2. Respring (or restart `identityservicesd`).
3. **IMPORTANT: You MUST re-register FaceTime.** Open **Settings → FaceTime**, toggle **FaceTime OFF**, wait **5 seconds**, and toggle it back **ON**. *(If Group FaceTime still doesn't work after toggling, sign out of your Apple Account in FaceTime settings and sign back in.)*

Installing alone does not update Apple's cached registration. Toggling FaceTime forces `identityservicesd` to send a fresh `id-register` request with `x-protocol-version: 1850`.

**To uninstall:** Remove **FixMyFaceTime** from your package manager, respring, then toggle **Settings → FaceTime** OFF for 5 seconds and back ON to re-register your device's native protocol version (`1700`).

---

## How it works

On iOS 17.0, Apple's IDS backend still accepts `id-register` requests with `x-protocol-version: 1700` (`status=0`), **but** subsequent Group FaceTime (`com.apple.private.alloy.facetime.multi`) peer lookups return empty identity arrays (`0/N`, `IDSPeerIDManagerErrorDomain Code=3`).

Controlled testing showed that iOS 17.0 still speaks the full Group FaceTime and SharePlay protocol properly; Apple's server simply filters out registrations carrying the older `x-protocol-version` header:

- Changing `x-protocol-version` on `id-query` alone did not fix lookups.
- Spoofing `os-version`, `software-version`, `User-Agent`, `supports-ssrc`, or BAA headers was not required.
- Keeping native `os-version`, keys, certificates, and `id-query` `x-protocol-version: 1700` while changing **only** `x-protocol-version` on `IDSRegistrationMessage` to `1850` immediately restored `facetime.multi` lookups, outgoing/incoming multiway calls, and SharePlay.

### Why `1850`?

Any server-accepted value at or above Apple's backend cutoff should theoretically work. The exact minimum threshold between `1701` and `1850` was not bisected; `1850` is used because it matches what **iOS 18.5** sends natively and is verified to work cleanly. You can adjust `kFMTTargetProtocolVersion` in [Tweak.xm](Tweak.xm) when building from source.

### What the tweak touches

- Injects only into `identityservicesd` ([FixMyFaceTime.plist](FixMyFaceTime.plist)).
- Hooks only `-[IDSRegistrationMessage additionalMessageHeaders]`, guarded by an iOS 17 check, method encoding check (`@16@0:8`), and `isKindOfClass:`.
- Updates `x-protocol-version` to `1850` only when `0 < version < 1850` (preserving `NSString`/`NSNumber` type).
- No logging, no file writes, no extra frameworks, and no modification of keys, certificates, or device identifiers.

---

## Build the tweak

With Theos configured and an iPhoneOS SDK installed, build the release package from the repository root:

```sh
THEOS="$HOME/theos" gmake clean package FINALPACKAGE=1
```

---

<p align="center">
  <a href="https://github.com/shalamand3r/FixMyFaceTime/releases">
    <img src="https://img.shields.io/github/downloads/shalamand3r/FixMyFaceTime/total?style=plastic&logo=github&label=Downloads&color=34c759">
  </a>
</p>
