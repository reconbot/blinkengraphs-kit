# 13. An app can judge the internet by more than one host

The spec's Internet members all ask Cloudflare, so a network that blocks Cloudflare, or an outage there, reads as no internet. The iPhone app also measures a target, and a target can't be the evidence that its own silence is not the network's.

- **`ProbeConfig.references`** names the Probes that take an Internet member's role in place of its own URL. They run on Diagnostics' Link, at the member's interval, while the member is on.
- **The Verdict reads one per role: the one losing least**, so the internet works while any reference answers. The rules, their input and the vectors don't change; `Snapshot.judged` gives the stats that were read.
- **The spec's hosts by default.** Since spec 16 every app judges the internet by two (spec ADR 0015): the member's own URL and the next of `diagnostics.reference_hosts`. `references` is for an app that measures a target, which must not stand for the internet. Neither is saved with the config.
