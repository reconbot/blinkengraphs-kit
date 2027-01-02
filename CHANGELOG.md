# Changelog

## [9.1.0](https://github.com/reconbot/blinkengraphs-kit/compare/v9.0.0...v9.1.0) (2027-01-02)


### Features

* the Public Address can be looked up when the person asks ([#82](https://github.com/reconbot/blinkengraphs-kit/issues/82)) ([776c95d](https://github.com/reconbot/blinkengraphs-kit/commit/776c95dc5cfb444609de0e0cc25392746965f3b8))

## [9.0.0](https://github.com/reconbot/blinkengraphs-kit/compare/v8.3.0...v9.0.0) (2026-12-28)


### ⚠ BREAKING CHANGES

* `FaultDomain` has a new case, `internet`, which every exhaustive switch must name.

### Features

* provider loss is counted in pings, and blamed on nobody while the Gateway is unseen ([#77](https://github.com/reconbot/blinkengraphs-kit/issues/77)) ([98853d0](https://github.com/reconbot/blinkengraphs-kit/commit/98853d0072661706272b66d335ea99d7412a3078))

## [8.3.0](https://github.com/reconbot/blinkengraphs-kit/compare/v8.2.0...v8.3.0) (2026-12-28)


### Features

* a certificate name can be known only by the day it was seen ([#76](https://github.com/reconbot/blinkengraphs-kit/issues/76)) ([66aade1](https://github.com/reconbot/blinkengraphs-kit/commit/66aade15f8ee16987c599b6738ba05e1041a5c41))

## [8.2.0](https://github.com/reconbot/blinkengraphs-kit/compare/v8.1.0...v8.2.0) (2026-12-28)


### Features

* spec 16.3.0, Hacker no longer glows ([#74](https://github.com/reconbot/blinkengraphs-kit/issues/74)) ([b0ec9f2](https://github.com/reconbot/blinkengraphs-kit/commit/b0ec9f26b18572ba4205d81fca1add58f7297fea))

## [8.1.0](https://github.com/reconbot/blinkengraphs-kit/compare/v8.0.0...v8.1.0) (2026-12-28)


### Features

* find a domain's hostnames in the certificate index ([#71](https://github.com/reconbot/blinkengraphs-kit/issues/71)) ([a0f7616](https://github.com/reconbot/blinkengraphs-kit/commit/a0f7616dc608becd039a8ff343c18e1f6d08462e))

## [8.0.0](https://github.com/reconbot/blinkengraphs-kit/compare/v7.5.0...v8.0.0) (2026-12-28)


### ⚠ BREAKING CHANGES

* Verdict headlines are reworded, and the schedule lists each Internet role twice unless the app sets `ProbeConfig.references`.

### Features

* All reaches back to the oldest data, and a refused Gateway ping isn't loss ([#66](https://github.com/reconbot/blinkengraphs-kit/issues/66)) ([0b7c631](https://github.com/reconbot/blinkengraphs-kit/commit/0b7c631e88416d5817fe93385568ca91a9283dc2))
* spec 16, one plain Verdict judged by two hosts ([#65](https://github.com/reconbot/blinkengraphs-kit/issues/65)) ([8af1a32](https://github.com/reconbot/blinkengraphs-kit/commit/8af1a32f37a009c07b34c91769d62dfbaaec9eea))

## [7.5.0](https://github.com/reconbot/blinkengraphs-kit/compare/v7.4.0...v7.5.0) (2026-12-28)


### Features

* a shipped CRT Theme is offered only where the effect is drawn ([#63](https://github.com/reconbot/blinkengraphs-kit/issues/63)) ([101de69](https://github.com/reconbot/blinkengraphs-kit/commit/101de69f622cf18ceae6152d2dba98ba4c52ff02))

## [7.4.0](https://github.com/reconbot/blinkengraphs-kit/compare/v7.3.0...v7.4.0) (2026-12-28)


### Features

* the Style carries how strongly a Theme draws as a CRT ([#61](https://github.com/reconbot/blinkengraphs-kit/issues/61)) ([a9d4b73](https://github.com/reconbot/blinkengraphs-kit/commit/a9d4b7304f0b7d6da01b512b325602c32e00c00a))

## [7.3.0](https://github.com/reconbot/blinkengraphs-kit/compare/v7.2.2...v7.3.0) (2026-12-28)


### Features

* the Style carries the Theme's text glow ([#59](https://github.com/reconbot/blinkengraphs-kit/issues/59)) ([a58ab48](https://github.com/reconbot/blinkengraphs-kit/commit/a58ab482ebf612f250cbeb088aa2ca6290189bb0))

## [7.2.2](https://github.com/reconbot/blinkengraphs-kit/compare/v7.2.1...v7.2.2) (2026-12-27)


### Bug Fixes

* damaged history files and Themes from strangers are read safely ([#57](https://github.com/reconbot/blinkengraphs-kit/issues/57)) ([4159e8d](https://github.com/reconbot/blinkengraphs-kit/commit/4159e8d9169b7c8e36b54401a777964fe8d69747))

## [7.2.1](https://github.com/reconbot/blinkengraphs-kit/compare/v7.2.0...v7.2.1) (2026-12-27)


### Bug Fixes

* handle malformed chunk sizes and unprintable hop names ([#55](https://github.com/reconbot/blinkengraphs-kit/issues/55)) ([0f83577](https://github.com/reconbot/blinkengraphs-kit/commit/0f83577218dcc4924bd8626a734f53ffe710d497))

## [7.2.0](https://github.com/reconbot/blinkengraphs-kit/compare/v7.1.0...v7.2.0) (2026-12-26)


### Features

* the engine can keep History in memory only ([#49](https://github.com/reconbot/blinkengraphs-kit/issues/49)) ([95fa27f](https://github.com/reconbot/blinkengraphs-kit/commit/95fa27f9921f9bb1705cb95fec2971022167fbbd))
* the engine tells which address a Probe is sent to ([#52](https://github.com/reconbot/blinkengraphs-kit/issues/52)) ([ab728ea](https://github.com/reconbot/blinkengraphs-kit/commit/ab728eacb4ade9df8eaea8cd9b8133baee55f2ed))
* the Verdict can judge the internet by more than one host ([#53](https://github.com/reconbot/blinkengraphs-kit/issues/53)) ([99a88d7](https://github.com/reconbot/blinkengraphs-kit/commit/99a88d754ffdf03d714dd4caef98cf6a1c87c4d4))


### Bug Fixes

* loss on the local network is not blamed on the ISP ([#54](https://github.com/reconbot/blinkengraphs-kit/issues/54)) ([593cb7c](https://github.com/reconbot/blinkengraphs-kit/commit/593cb7c362f08f2aaff241a310313d2ea2a60af2))

## [7.1.0](https://github.com/reconbot/blinkengraphs-kit/compare/v7.0.0...v7.1.0) (2026-12-26)


### Features

* the code both apps copied, in one tested place ([#47](https://github.com/reconbot/blinkengraphs-kit/issues/47)) ([6cafd3e](https://github.com/reconbot/blinkengraphs-kit/commit/6cafd3e5044d1d33c832f3bc54030247fb55f5fe))

## [7.0.0](https://github.com/reconbot/blinkengraphs-kit/compare/v6.1.2...v7.0.0) (2026-12-26)


### ⚠ BREAKING CHANGES

* ProbeStats.of takes latencySeconds, HopTrace takes latencyWindow, HopRow gains p95Ms, and ShownLatency.value no longer takes stats.

### Features

* latency is p95 of the last 10 s ([#45](https://github.com/reconbot/blinkengraphs-kit/issues/45)) ([44d76f4](https://github.com/reconbot/blinkengraphs-kit/commit/44d76f4dd1d1853060fb3a21021c824a8ff5fc33))

## [6.1.2](https://github.com/reconbot/blinkengraphs-kit/compare/v6.1.1...v6.1.2) (2026-12-26)


### Bug Fixes

* the Path skips a trace member whose hop table is empty ([#43](https://github.com/reconbot/blinkengraphs-kit/issues/43)) ([abff64a](https://github.com/reconbot/blinkengraphs-kit/commit/abff64a298b18292a459f152d7b5c47c99833c9b))

## [6.1.1](https://github.com/reconbot/blinkengraphs-kit/compare/v6.1.0...v6.1.1) (2026-12-26)


### Bug Fixes

* a Probe set to an adapter goes on while the default route settles or is down ([#41](https://github.com/reconbot/blinkengraphs-kit/issues/41)) ([670206b](https://github.com/reconbot/blinkengraphs-kit/commit/670206b0168a72304475f73d5fecba29d0b96cff))

## [6.1.0](https://github.com/reconbot/blinkengraphs-kit/compare/v6.0.0...v6.1.0) (2026-12-25)


### Features

* a Probe or Hop Trace runs on the adapter its via names ([#38](https://github.com/reconbot/blinkengraphs-kit/issues/38)) ([faaa3fe](https://github.com/reconbot/blinkengraphs-kit/commit/faaa3fe8b4f8abfde297f9e1d81a263693ff564e))

## [6.0.0](https://github.com/reconbot/blinkengraphs-kit/compare/v5.0.0...v6.0.0) (2026-12-23)


### ⚠ BREAKING CHANGES

* VerdictInput loses pathUp, viaMissing, sincePauseS and windowS; FaultDomain and Rule gain checking; RuleStep has fixed steps with an id and an exit.

### Features

* the Verdict is a state machine over one rule flow ([#34](https://github.com/reconbot/blinkengraphs-kit/issues/34)) ([3342b86](https://github.com/reconbot/blinkengraphs-kit/commit/3342b869c7e220520aeef73474e8f6920d7ad87d))

## [5.0.0](https://github.com/reconbot/blinkengraphs-kit/compare/v4.8.0...v5.0.0) (2026-12-22)


### ⚠ BREAKING CHANGES

* HopTrace.record(_:) is now record(sweep:), which takes one sweep's results.

### Features

* latency graph data for each Hop ([#31](https://github.com/reconbot/blinkengraphs-kit/issues/31)) ([9f36cb7](https://github.com/reconbot/blinkengraphs-kit/commit/9f36cb7076b302adcf3b04308ebc1c918553d788))

## [4.8.0](https://github.com/reconbot/blinkengraphs-kit/compare/v4.7.0...v4.8.0) (2026-12-21)


### Features

* Verdict.walk lists each rule as the Verdict checked it ([#29](https://github.com/reconbot/blinkengraphs-kit/issues/29)) ([f71aee6](https://github.com/reconbot/blinkengraphs-kit/commit/f71aee67e5a468ba470c3de028e9c22255d1f1a9))

## [4.7.0](https://github.com/reconbot/blinkengraphs-kit/compare/v4.6.0...v4.7.0) (2026-12-21)


### Features

* PathLine, the Path's stops from Diagnostics (spec 13.5.0) ([#28](https://github.com/reconbot/blinkengraphs-kit/issues/28)) ([9216eea](https://github.com/reconbot/blinkengraphs-kit/commit/9216eea28d5f5346520fa85730b546601e9c5bf5))


### Bug Fixes

* replace deprecated String(cString:) on buffers ([#26](https://github.com/reconbot/blinkengraphs-kit/issues/26)) ([006717d](https://github.com/reconbot/blinkengraphs-kit/commit/006717db65919bc11ba76dd6cca6396a689f58f2))

## [4.6.0](https://github.com/reconbot/blinkengraphs-kit/compare/v4.5.0...v4.6.0) (2026-12-20)


### Features

* support tvOS 18 ([#24](https://github.com/reconbot/blinkengraphs-kit/issues/24)) ([4c8cbf6](https://github.com/reconbot/blinkengraphs-kit/commit/4c8cbf696e2eaa65ff9c6cc27f97d7bc6c5ac455))

## [4.5.0](https://github.com/reconbot/blinkengraphs-kit/compare/v4.4.0...v4.5.0) (2026-12-19)


### Features

* ProbeEngine takes a desktop's local details, upload peak and wake resume, and shows Episodes ([#21](https://github.com/reconbot/blinkengraphs-kit/issues/21)) ([56ac75e](https://github.com/reconbot/blinkengraphs-kit/commit/56ac75e7638627347c2339b0f4d4d9a033e0c716))

## [4.4.0](https://github.com/reconbot/blinkengraphs-kit/compare/v4.3.0...v4.4.0) (2026-12-19)


### Features

* ProbeEngine, the Probe scheduler both Apple apps run ([#18](https://github.com/reconbot/blinkengraphs-kit/issues/18)) ([3c59a17](https://github.com/reconbot/blinkengraphs-kit/commit/3c59a1763f22c6bc882ccfd3bff991919500470f))

## [4.3.0](https://github.com/reconbot/blinkengraphs-kit/compare/v4.2.0...v4.3.0) (2026-12-19)


### Features

* BlinkengraphsNet, the Probe sockets and lookups both Apple apps share ([#16](https://github.com/reconbot/blinkengraphs-kit/issues/16)) ([8442174](https://github.com/reconbot/blinkengraphs-kit/commit/8442174e19ddc4d1a73810516578d3ef8da057f1))

## [4.2.0](https://github.com/reconbot/blinkengraphs-kit/compare/v4.1.0...v4.2.0) (2026-12-19)


### Features

* HistoryStore and local series in History, for the macOS Panel ([#14](https://github.com/reconbot/blinkengraphs-kit/issues/14)) ([ee59133](https://github.com/reconbot/blinkengraphs-kit/commit/ee59133aef65986f41b826ca20ea7085ae31e36d))

## [4.1.0](https://github.com/reconbot/blinkengraphs-kit/compare/v4.0.0...v4.1.0) (2026-12-19)


### Features

* the spec's Records, for command lines and History exports ([#12](https://github.com/reconbot/blinkengraphs-kit/issues/12)) ([2fff5fe](https://github.com/reconbot/blinkengraphs-kit/commit/2fff5fe7fc80e146c3ba081b0cbee01833363055))

## [4.0.0](https://github.com/reconbot/blinkengraphs-kit/compare/v3.1.0...v4.0.0) (2026-12-19)


### ⚠ BREAKING CHANGES

* Finding gains rule, headlines change, and Defaults requires the verdict key from spec 13.

### Features

* follow spec 13.2.0: Settling, Episodes and headlines that name URLs ([#10](https://github.com/reconbot/blinkengraphs-kit/issues/10)) ([73c05e3](https://github.com/reconbot/blinkengraphs-kit/commit/73c05e32eee6a526f67a25fb34615625d45c2994))

## [3.1.0](https://github.com/reconbot/blinkengraphs-kit/compare/v3.0.0...v3.1.0) (2026-12-08)


### Features

* follow spec 10.2.0: the Wake Delay ([#8](https://github.com/reconbot/blinkengraphs-kit/issues/8)) ([9bdcc15](https://github.com/reconbot/blinkengraphs-kit/commit/9bdcc15057167b30a3e04271ebf37a890a14e0b1))

## [3.0.0](https://github.com/reconbot/blinkengraphs-kit/compare/v2.0.0...v3.0.0) (2026-12-08)


### ⚠ BREAKING CHANGES

* Probe, Defaults, VerdictInput, Measurements, ReportInput and HistoryKey changed shape; Sample, TargetLayout and Readout are removed.

### Features

* follow spec 10.0.0: one Probe model, Diagnostics by role, Themes ([#5](https://github.com/reconbot/blinkengraphs-kit/issues/5)) ([ac8b8f0](https://github.com/reconbot/blinkengraphs-kit/commit/ac8b8f0301e91e8b5cefb7c3c59d6fe4b9005a78))

## [2.0.0](https://github.com/reconbot/blinkengraphs-kit/compare/v1.0.0...v2.0.0) (2026-11-23)


### ⚠ BREAKING CHANGES

* VerdictInput.sample is a Sample, not [String: Double].

### Features

* History that crashes launch twice in a row is deleted (reconbot/blinkengraphs-ios[#44](https://github.com/reconbot/blinkengraphs-kit/issues/44)) ([091a784](https://github.com/reconbot/blinkengraphs-kit/commit/091a7840aada1a78d03df883a553338f1f776b1e))
* the Local rules read platform-neutral Metrics (spec 6.0.0) ([#2](https://github.com/reconbot/blinkengraphs-kit/issues/2)) ([4703f0a](https://github.com/reconbot/blinkengraphs-kit/commit/4703f0a90d4b5e1a96e0f5ec4319d87b8c682f76))


### Bug Fixes

* launch no longer crashes when no History is saved yet (reconbot/blinkengraphs-ios[#42](https://github.com/reconbot/blinkengraphs-kit/issues/42)) ([300ef01](https://github.com/reconbot/blinkengraphs-kit/commit/300ef01e3ab983e933dfda9db388b786e3ea5ecd))

## 1.0.0 (2026-11-23)


### Features

* BlinkengraphsCore as a standalone package, shared by the iOS and macOS apps ([9496f3a](https://github.com/reconbot/blinkengraphs-kit/commit/9496f3ad86ec891f04b2119e02d01372f235de53))
