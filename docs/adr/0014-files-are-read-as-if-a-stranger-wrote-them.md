# 14. Files are read as if a stranger wrote them

**Status:** accepted

History's files outlive crashes, full disks and clocks that were wrong, and a Theme file can come from anyone. None of what they hold may stop the app, hang it or end recording. `DamagedFileTests` reads both with their bytes and values changed at random.

- A History record is read only if recording could have made it: a Pause that ends after it begins, a Row whose extremes and histogram agree with its count. The first that isn't ends the file, as a torn one does.
- Raw, Pauses and written steps from more than an hour after the launch came from a clock that was wrong then, and are left out. A launch before November 2023 has a wrong clock itself, so it leaves out nothing.
- The first write of a launch to a Raw file that is already there rewrites its whole records first. Appended after a torn one, they would never be read.
- A Theme file stops at 1 MB, and its name is drawn as one line of 60 characters without the ones that reorder or stack over the text around it. A router's name with piled accents isn't drawn.

`LoadBreaker` still deletes History that stops two launches in a row, for what these rules miss.
