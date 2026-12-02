# tabclip

Shares the clipboard between a Mac and an Android phone or tablet on a USB cable, as text, both ways. `tabclip on` starts it, `tabclip off` stops it, and nothing runs in between.

A small Swift program ([bridge.swift](bridge.swift)) starts the scrcpy server on the device over adb with video and audio off, and uses only its clipboard messages:

- Mac → device: it checks the Mac clipboard twice a second and sends new text.
- Device → Mac: the scrcpy server reports every device clipboard change.

No app is installed on the device, and the server file is deleted from it once connected.

## Needs

- macOS with the Xcode command line tools (`swiftc`)
- adb (Android platform-tools); the default path is `~/Library/Android/sdk/platform-tools/adb`, or set `ADB`
- USB debugging turned on in the device's developer options
- `scrcpy-server` v5.0.1 from [scrcpy](https://github.com/Genymobile/scrcpy) (Apache-2.0), downloaded below, not included here

## Install

```bash
git clone https://github.com/Behzadfarooq/tabclip ~/.local/share/tabclip
cd ~/.local/share/tabclip
curl -L -o scrcpy-server https://github.com/Genymobile/scrcpy/releases/download/v5.0.1/scrcpy-server-v5.0.1
shasum -a 256 scrcpy-server   # must print 764eb6f79811d5211fe9df341120882ba9994c7a61b897d7bf3fb662e53bc536
swiftc -O -swift-version 5 -o bridge bridge.swift
ln -s ~/.local/share/tabclip/tabclip ~/.local/bin/tabclip   # any folder on your PATH
```

## Use

`tabclip on`, `tabclip off`, or `tabclip` to see whether it is on.

## Privacy

Text you copy on the Mac lands in the device clipboard, where any Android app can read it. Items that password managers mark as concealed or transient are skipped. Only a device on USB is used (`adb -d`), never one on Wi-Fi.
