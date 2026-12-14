## Install on an Apple silicon Mac

1. Download **SWE-Factory.dmg** below and open it.
2. Drag **SWE Factory** into **Applications**. Eject the disk image.
3. Press **⌘ Space**, type **SWE Factory**, and press **Return**.

Requires macOS 14 or later and Apple's Command Line Tools for the Python reader. If the tools are missing, run `xcode-select --install` once. This build is ad hoc signed and has no Apple notarization. If macOS asks for confirmation, review [Apple’s first-open guidance](https://support.apple.com/en-us/102445).

## Updates

Choose **SWE Factory → Check for Updates…**. Sparkle can also notify you when an update is ready. It verifies the signed feed and disk image before installing an update you accept.

**Upgrading from 0.2.0** requires a one-time manual install. That version could not start Sparkle. Quit the app and replace it in its current folder using the download above. The same steps work for older builds without the update menu. Starting in 0.2.1, Sparkle verifies the download before extracting it and can check for updates normally.
