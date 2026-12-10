---
version: 0.3.6
headline: Make room works with Microsoft accounts again
---
- Fixed: **Make room works with Microsoft accounts again.** On some PCs it stopped before its restart. hop now tries a second way when Windows says no.
- Fixed: **The shrink tool's buttons answer straight away.** They no longer wait for Windows to measure C:.
- Changed: **hop opens faster when it's finishing something.** Restart, Undo and Clean up no longer wait for C: to be measured.
- Changed: **Safer as administrator.** hop only loads Windows' own files, runs Windows' tools by their full path and only downloads over HTTPS.
- Fixed: **Startup entries that confused hop are read correctly.** Some firmware stores them in ways hop didn't expect.
- Changed: **Bug reports hide more.** Shortened account folders, download tokens and proxy passwords are taken out.
