## SWE Factory 0.6.0

### Start and recover agents

- **New Agent** uses the selected agent’s Mac when you’re viewing all Macs. Each draft stays with the Mac, login, Factory checkout and runtime you chose. Use **Saved drafts → Move Draft Here** to transfer it.
- If the checkout changes before creation, choose the project again and review the draft. If the connection drops during launch, use **Check Previous Launch**. It looks up the original workspace without creating another agent or resending your task.
- **Send Task** lets you review an unsent follow-up after reconnecting to the same verified session. If delivery is uncertain, check Herdr before sending again. Draft text stays in memory until you quit. Unconfirmed launch IDs survive a restart.

### Work across two Macs

- Before unplugging the cable, open **Macs → SSH connections** and verify a second SSH destination for the same Mac and login. Monitoring can switch connections automatically. Reopen the terminal yourself after a switch.
- Turn on the bell in **All agents** to get notified when an independent agent finishes or becomes blocked. Opening a notification rechecks the original agent.
- Inspect a blocked launch without confirming it. Compare lease readings when Macs disagree about a job’s owner. For a hold or escalation, use **Copy Job ID** to continue in the Factory owner session. Approvals stay there.

See the [screenshot gallery](https://github.com/goodwiins/swe-factory-app/blob/v0.6.0/docs/screenshots/README.md). The embedded terminal remains a preview. Simultaneous viewers, physical network interruptions, sleep, VoiceOver and notification delivery on two Macs still need testing. See the [verification notes](https://github.com/goodwiins/swe-factory-app/blob/v0.6.0/docs/agent-controls-verification.md).

## Install on an Apple silicon Mac

1. Download **SWE-Factory.dmg** below and open it.
2. Drag **SWE Factory** into **Applications**. Eject the disk image.
3. Press **⌘ Space**, type **SWE Factory**, and press **Return**.

Requires macOS 14 or later and Apple's Command Line Tools for the Python reader. If the tools are missing, run `xcode-select --install` once. This build is ad hoc signed and has no Apple notarization. If macOS asks for confirmation, review [Apple’s first-open guidance](https://support.apple.com/en-us/102445).

## Updates

Starting in 0.2.2, automatic updates are on by default. While SWE Factory is open, Sparkle checks daily, verifies the signed feed and download, and prepares the update in the background. Quit the app normally to finish installing a ready update. macOS may ask for permission.

Choose **SWE Factory → Check for Updates…** to update sooner. Turn off **SWE Factory → Install Updates Automatically** to review each update before installing it. This setting is saved separately on each Mac.

**Upgrading from 0.2.0** requires a one-time manual install. That version could not start Sparkle. Quit the app and replace it in its current folder using the download above. The same steps work for older builds without the update menu. Starting in 0.2.1, Sparkle verifies the download before extracting it and can check for updates normally.
