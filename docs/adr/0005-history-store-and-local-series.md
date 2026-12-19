# 5. The History store and local series live here

**Status:** accepted. Supersedes ADR 0003's "Local Probes have a last read, not History".

The macOS app's Panel draws ranges from 1m to All for CPU, memory, disk and network, and its command line exports them, as Windows does. So local series need History, and both apps need the same files.

- **`HistoryStore` moved here from the iOS app.** It is Foundation only. It writes Raw in 10-minute files and the Archives in one file, as iOS ADR 0016 describes, and now `episodes.json` too. Each app passes its directory; `HistoryStore.applicationSupport` is where both keep it.
- **`Measurements.recordLocal` records one value of a local series** under `Link.local`, whatever Link is current, unless a Pause covers it. The app maps its counters to the scheme's series (spec `rules/probe.md`, "Schemes"), since only it knows them.
- **A value record** (tag 10, 15 bytes) holds what a 9-byte result can't: a fraction, or 65 535 and above, such as a byte rate. Files written before read unchanged. A file holding one stops an older kit at that record, which keeps everything before it.
- `RawResult.rttMs` holds a local series' value too. Renaming it would break both apps for no gain.
