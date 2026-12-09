# PhoneMirror

Mirror your iPhone screen into a window on your Windows PC over the USB cable.

```
iPhone                                         PC
┌────────────────────────┐   USB cable    ┌─────────────────────────────┐
│ PhoneMirror broadcast  │ ─────────────▶ │ Apple Mobile Device Service │
│ extension (ReplayKit)  │  JPEG frames   │   (usbmux, port 27015)      │
│ serves 127.0.0.1:7878  │                │            │                │
└────────────────────────┘                │   PhoneMirror.exe window    │
                                          └─────────────────────────────┘
```

No Wi-Fi involved, and nothing is sent anywhere except over the cable.

## What you need

- **PC:** Windows 10/11 with Apple's USB drivers installed. Get them from either the
  **Apple Devices** app (Microsoft Store) or **iTunes**. You don't need to open
  either app; it just has to be installed.
- **iPhone:** iOS 15 or later, with the PhoneMirror IPA installed.

## 1. Get the files built

### Easiest: let GitHub build both for you
1. Create a new (private is fine) GitHub repo and upload this whole folder,
   including the hidden `.github` folder.
2. Open the repo's **Actions** tab. The "Build PhoneMirror" run starts by itself and
   takes about 5 minutes.
3. Open the finished run and download the two artifacts at the bottom:
   - **PhoneMirror-ipa**: unzip it to get `PhoneMirror.ipa`
   - **PhoneMirror-exe**: unzip it to get `PhoneMirror.exe`

### Or build them yourself
- **IPA (needs a Mac with Xcode):** `brew install xcodegen`, then `cd ios && xcodegen generate`
  and open `PhoneMirror.xcodeproj`. Set your Team under Signing for **both** targets
  (PhoneMirror and PhoneMirrorBroadcast), then run on your phone.
- **EXE:** install Python from python.org, then double-click `windows\build_exe.bat`.
  Or skip the exe and double-click `windows\run.bat`.

## 2. Install the IPA

The IPA is unsigned, so sign it with whatever you normally use (Sideloadly,
AltStore, TrollStore, a dev certificate...). It contains an app extension
(`PlugIns/PhoneMirrorBroadcast.appex`). Make sure your tool signs extensions too.
Sideloadly and AltStore both do this by default.

## 3. Use it

1. Plug the iPhone into the PC. Unlock it and tap **Trust** if it asks.
2. Open **PhoneMirror.exe** on the PC. It shows "iPhone found".
3. On the iPhone, open **PhoneMirror**, tap the round button, choose **PhoneMirror**
   and tap **Start Broadcast**. *(Or use Control Center: long-press Screen Recording,
   then PhoneMirror, then Start Broadcast.)*
4. The screen appears on the PC. To stop, tap the red pill at the top of the iPhone.

**PC window keys:** `F11` or double-click toggles fullscreen · `Esc` leaves fullscreen ·
`T` toggles always-on-top · `S` saves a screenshot to your Pictures folder.
The title bar shows the live frame rate.

## Tuning

Change these at the top of `ios/Broadcast/SampleHandler.swift`:

| Setting       | Default | Effect                                          |
|---------------|---------|-------------------------------------------------|
| `maxLongSide` | 1600    | Resolution sent to the PC (higher means sharper) |
| `jpegQuality` | 0.7     | Image quality, 0 to 1                           |
| `maxFPS`      | 30      | Frame-rate cap                                  |

## Notes and limits

- This is view-only. You can't control the phone from the PC; iOS doesn't let
  third-party apps do that.
- Apps that block screen recording (Netflix, some banking apps, DRM video) show up
  black. That's iOS, not a bug.
- If the picture freezes, the screen probably just isn't changing. iOS only sends
  new frames when something on screen moves.
- iOS limits broadcast extensions to about 50 MB of memory. If the broadcast stops
  by itself on an older phone, lower `maxLongSide` to around 1200.
- The viewer also runs on macOS and Linux (`python3 windows/phonemirror.py`),
  using usbmuxd.
