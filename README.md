<p align="center"><img src="https://raw.githubusercontent.com/reconbot/blinkengraphs/main/brand/icon.svg" width="96" height="96" alt="blinkengraphs icon: three bars in blue, green and light blue"></p>

<h1 align="center">blinkengraphs-kit</h1>

<p align="center">The Swift package behind blinkengraphs on Mac, iPhone, iPad and Apple TV.</p>

**Looking for the app?** [Download blinkengraphs](https://github.com/reconbot/blinkengraphs#download). It tells you whether a slow connection is your computer, your Wi-Fi or your internet provider.

This repository is for developers. It implements the [spec](https://github.com/reconbot/blinkengraphs)'s rules in Swift, verified by the spec's test vectors, for the [iOS and tvOS](https://github.com/reconbot/blinkengraphs-ios) and [macOS](https://github.com/reconbot/blinkengraphs-mac) apps.

| Product | Contents |
|---|---|
| `BlinkengraphsCore` | Probe stats, Hop Trace, which Link each Probe uses, Meter scaling, History, defaults, Themes and the Verdict. Foundation only, so it also runs on Linux |
| `BlinkengraphsNet` | The network Probes, their scheduling and lookups, and watching each Link, on Apple platforms |
| `CertificateNames` | The hostnames under a domain that public certificates name, from the spec's index files |

## Use

```swift
.package(url: "https://github.com/reconbot/blinkengraphs-kit", exact: "8.3.0"), // x-release-please-version
// target dependency:
.product(name: "BlinkengraphsCore", package: "blinkengraphs-kit"),
```

## Test

```sh
git submodule update --init
swift test                                   # against the pinned spec
BLINKENGRAPHS_SPEC=../spec swift test        # against another spec checkout
```

Runs on macOS and Linux (Swift 6). Builds for iOS 18, tvOS 18 and macOS 15.

## Repositories

| Repo | Contents |
|---|---|
| [blinkengraphs](https://github.com/reconbot/blinkengraphs) | Start here: what it is, downloads, and the shared spec |
| [blinkengraphs-win](https://github.com/reconbot/blinkengraphs-win) | Windows 11 app and command line (Rust) |
| [blinkengraphs-linux](https://github.com/reconbot/blinkengraphs-linux) | Linux command line (Rust) |
| [blinkengraphs-mac](https://github.com/reconbot/blinkengraphs-mac) | macOS menu bar app (Swift) and command line (Rust) |
| [blinkengraphs-ios](https://github.com/reconbot/blinkengraphs-ios) | iPhone, iPad and Apple TV app (Swift) |
| [blinkengraphs-android](https://github.com/reconbot/blinkengraphs-android) | Android app (Kotlin) |
| [blinkengraphs-kit](https://github.com/reconbot/blinkengraphs-kit) | Swift package the Apple apps share |
| [blinkengraphs-rs](https://github.com/reconbot/blinkengraphs-rs) | Rust crates the Windows and Linux programs share |

## License

[MIT](LICENSE)
