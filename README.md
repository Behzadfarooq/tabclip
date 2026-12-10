# tabclip

Shares the clipboard between a Mac and an Android phone or tablet, as text, both ways: over the USB cable when it is plugged in, otherwise over Wi-Fi. `tabclip on` starts it, `tabclip off` stops it, and nothing runs in between.

A small Swift program ([bridge.swift](bridge.swift)) starts the scrcpy server on the device over adb with video and audio off, and uses only its clipboard messages:

- Mac → device: it checks the Mac clipboard twice a second and sends new text.
- Device → Mac: the scrcpy server reports every device clipboard change.

No app is installed on the device, and the server file is deleted from it once connected.

## Needs

- macOS with the Xcode command line tools (`swiftc`)
- adb (Android platform-tools); the default path is `~/Library/Android/sdk/platform-tools/adb`, or set `ADB`
- USB debugging turned on in the device's developer options
- For Wi-Fi (Android 11 or later, on the same network as the Mac): Wireless debugging turned on, and this Mac paired once (below)
- `scrcpy-server` exactly v5.0.1 from [scrcpy](https://github.com/Genymobile/scrcpy) (Apache-2.0), downloaded below, not included here; the bridge asks for that version and the server refuses any other
- This folder at `~/.local/share/tabclip`: the script and the bridge both use that path

## Install

```bash
git clone https://github.com/Behzadfarooq/tabclip ~/.local/share/tabclip
cd ~/.local/share/tabclip
curl -L -o scrcpy-server https://github.com/Genymobile/scrcpy/releases/download/v5.0.1/scrcpy-server-v5.0.1
shasum -a 256 scrcpy-server   # must print 764eb6f79811d5211fe9df341120882ba9994c7a61b897d7bf3fb662e53bc536
swiftc -O -swift-version 5 -o bridge bridge.swift
ln -s ~/.local/share/tabclip/tabclip ~/.local/bin/tabclip   # any folder on your PATH
```

For Wi-Fi, pair once. On the device, open Developer options and tap the words **Wireless debugging** (not just its switch), allow the network, then tap **Pair device with pairing code**. On the Mac, run this; check that the address it prints matches the one under the code on the device's screen, then type the 6-digit code:

```bash
A=~/Library/Android/sdk/platform-tools/adb; until P=$(ADB_MDNS_OPENSCREEN=0 $A mdns services | awk '/_adb-tls-pairing/ {print $NF; exit}'); [ -n "$P" ]; do sleep 1; done; echo "pairing with $P"; $A pair "$P"
```

## Use

`tabclip on`, `tabclip off`, or `tabclip` to see whether it is on and whether it is connected over USB or Wi-Fi. If the device drops off, the bridge waits and reconnects, over whichever way is there; on Wi-Fi it checks every 3 seconds for the cable and moves to it once plugged in.

It uses one device only: the first one it connects to, whose serial number it saves in `serial` in this folder. Other Android devices on the cable or the network are ignored. To use a different device, delete or edit that file. After a dropped connection, adb sometimes stops seeing the device on the cable until its server restarts. When macOS sees the device on the cable for about 10 seconds but adb does not, the bridge restarts adb by itself, which also ends any other tool's adb connections.

Over Wi-Fi:
- tabclip starts adb with `ADB_MDNS_OPENSCREEN=0`, macOS's own network discovery, because adb's built-in one did not see the device here. If another tool started adb first without it, Wi-Fi may stay on "waiting"; `adb kill-server` and `tabclip on` again fixes it.
- Android turns Wireless debugging off after a restart and when the device moves to another Wi-Fi network; turn it back on (the pairing stays).
- With the device unplugged and its screen off, Android's power saving can drop the connection; it comes back when the device wakes.

## Privacy

While tabclip is on, every text copy goes across: from the Mac into the device clipboard, where any Android app can read it, and from the device to the Mac. Items that password managers mark as concealed or transient are skipped. Over Wi-Fi the connection is Android's Wireless debugging, which is encrypted and accepts only paired computers; while it is on, any computer you have paired on that network can reach the device. `tabclip off` stops the sharing but leaves Wireless debugging on. To close that access, turn off **Wireless debugging** in Developer options; to remove this Mac, open its page, tap the Mac under **Paired devices**, and choose **Forget**. **Revoke USB debugging authorizations** in Developer options removes every computer at once.
