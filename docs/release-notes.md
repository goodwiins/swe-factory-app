## Manage Herdr agents in SWE Factory 0.5.0

- Press **⌘N**, choose a Mac and select one of its available Factory projects. If there is only one project, the app selects it for you. New agents can no longer start in your home directory.
- Start Codex or Claude Code with an optional first task. In **All agents**, select an independent agent to send a follow-up task, rename it or interrupt a running turn with Escape.
- **Open Terminal** streams the selected agent’s terminal locally or over SSH. **Detach and Close** leaves the agent running. After a disconnect, check Herdr before reconnecting or retrying a task.

These controls require a verified independent agent. Factory-managed jobs keep their existing ownership and approval process. The app disables controls when it cannot verify ownership.

The embedded terminal is a preview. Simultaneous viewers and physical network interruptions still need testing on two Macs. See the [verification notes](https://github.com/goodwiins/swe-factory-app/blob/v0.5.0/docs/agent-controls-verification.md).

## Install on an Apple silicon Mac

1. Download **SWE-Factory.dmg** below and open it.
2. Drag **SWE Factory** into **Applications**. Eject the disk image.
3. Press **⌘ Space**, type **SWE Factory**, and press **Return**.

Requires macOS 14 or later and Apple's Command Line Tools for the Python reader. If the tools are missing, run `xcode-select --install` once. This build is ad hoc signed and has no Apple notarization. If macOS asks for confirmation, review [Apple’s first-open guidance](https://support.apple.com/en-us/102445).

## Updates

Starting in 0.2.2, automatic updates are on by default. While SWE Factory is open, Sparkle checks daily, verifies the signed feed and download, and prepares the update in the background. Quit the app normally to finish installing a ready update. macOS may ask for permission.

Choose **SWE Factory → Check for Updates…** to update sooner. Turn off **SWE Factory → Install Updates Automatically** to review each update before installing it. This setting is saved separately on each Mac.

**Upgrading from 0.2.0** requires a one-time manual install. That version could not start Sparkle. Quit the app and replace it in its current folder using the download above. The same steps work for older builds without the update menu. Starting in 0.2.1, Sparkle verifies the download before extracting it and can check for updates normally.
