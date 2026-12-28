# 15. Certificate names are a module of their own

**Status:** accepted; implements the spec's `rules/certificate-names.md`.

`CertificateNames` finds a domain's hostnames in the certificate index. It is a product of its own (ADR 0001), because an app that doesn't look up domains, such as the Mac's or a widget, has no use for it.

- **The app brings the transport.** `search` is given a function that reads a range of a file, so tests read the spec's vectors from disk, and an app chooses its own time limits and caching.
- **Brotli is Apple's**, from the Compression framework, on every system the kit supports. Foundation has none on Linux, where the tests load the system's `libbrotlidec`, so CI there needs `libbrotli1`, which curl brings. macOS CI runs the same tests with Apple's.
- **What it reads came over the internet** (ADR 0014): each count and length is checked before it is used, and a test reads thousands of damaged files.
