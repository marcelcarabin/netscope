# netscope

A macOS app that shows what your network is doing. The app and its bundle are named **MNet**; the repository is named netscope.

## What it shows

- Wi-Fi signal, channel and nearby networks, with a history of the air
- Internet and router latency, and a speed test
- The devices on the LAN, with name, maker, open services and latency
- Per-app network traffic (Activity page)
- Nearby Bluetooth devices
- A security check of the router and DNS setup

## Requirements

- macOS 14 or later
- Command Line Tools (`swiftc`); no Xcode project is needed

## Build

```
./build.sh [destination.app]
```

This builds `MNet.app` into `~/Applications` by default. `build.sh` downloads Wireshark's `manuf` file (the MAC vendor table) the first time it runs and caches it in `build/manuf.txt`, so the first build needs network access. If the download fails, the build continues and vendors show as Unknown.

The app is signed with an Apple Development or Developer ID identity if one is in your keychain, otherwise ad-hoc. With an ad-hoc signature macOS asks for Location, Bluetooth and Local Network permissions again after every build.

## Optional root helper

macOS gives ordinary apps an empty ARP table and no per-process traffic counters. Without the helper, devices show no MAC address or maker and the Activity page stays empty.

The helper is a launchd job (`local.netscope.arp`, plist at `/Library/LaunchDaemons/local.netscope.arp.plist`) that runs as root every 5 seconds and executes two Apple tools:

- `/usr/sbin/arp -an`, written to `/Library/Application Support/Netscope/arp.txt`
- `/usr/bin/nettop -P -L 1 -x -J bytes_in,bytes_out`, written to `/Library/Application Support/Netscope/nettop.txt`

The files are owned by the user who installed the helper and are readable only by that user. The job runs no other code.

Install or remove it from the app: on the Home page, in the System helper card, choose Install helper (asks for an administrator password) or Remove helper. Removing it unloads the job and deletes the plist and both output files. Reinstall the helper after updating the app to apply changes to the job.

## Privacy and network

MNet makes these outbound requests:

- `https://ipinfo.io/json`: public IP address and ISP, on the Home page (`Sources/NetMonitor.swift:134`)
- `https://speed.cloudflare.com`: download and upload traffic, only when you run the speed test (`Sources/SpeedTest.swift:62`)
- ICMP ping to `1.1.1.1` for the internet latency graph (`Sources/NetMonitor.swift:149`)
- UPnP requests to devices on your LAN: a multicast SSDP search, a description fetch from each device that answers (`Sources/LANScanner.swift:821`, `Sources/LANScanner.swift:859`), and read-only SOAP requests to the router for its external address, link status, port mappings and link properties (`Sources/Security.swift:70-89`, `Sources/Security.swift:109`)

The Wi-Fi, Bluetooth and LAN data stays on your Mac. Saved state (known devices, speed test results, Wi-Fi events and channel history, coverage spots) is kept as JSON under `~/Library/Application Support/MNet`.

## License

MIT. See [LICENSE](LICENSE).
