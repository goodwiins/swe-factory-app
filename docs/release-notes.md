## Active Jobs in 0.3.0

- Separate open jobs from confirmed work. Switch between list and board, then filter by Mac, activity, repository, phase or CI.
- Follow blockers, see failed checks and expand review history on either Mac. Inspect the job age, last recorded change and lease heartbeat when available.
- Spot offline Macs and keep their last readings without counting stale agents as working.
- Use the bell in Active Jobs to opt in to completion and decision notifications. Keep the window open for alerts.

## Install on an Apple silicon Mac

1. Download **SWE-Factory.dmg** below and open it.
2. Drag **SWE Factory** into **Applications**. Eject the disk image.
3. Press **⌘ Space**, type **SWE Factory**, and press **Return**.

Requires macOS 14 or later and Apple's Command Line Tools for the Python reader. If the tools are missing, run `xcode-select --install` once. This build is ad hoc signed and has no Apple notarization. If macOS asks for confirmation, review [Apple’s first-open guidance](https://support.apple.com/en-us/102445).

## Updates

Starting in 0.2.2, automatic updates are on by default. While SWE Factory is open, Sparkle checks daily, verifies the signed feed and download, and prepares the update in the background. Quit the app normally to finish installing a ready update. macOS may ask for permission.

Choose **SWE Factory → Check for Updates…** to update sooner. Turn off **SWE Factory → Install Updates Automatically** to review each update before installing it. This setting is saved separately on each Mac.

**Upgrading from 0.2.0** requires a one-time manual install. That version could not start Sparkle. Quit the app and replace it in its current folder using the download above. The same steps work for older builds without the update menu. Starting in 0.2.1, Sparkle verifies the download before extracting it and can check for updates normally.
