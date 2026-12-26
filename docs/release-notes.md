## SWE Factory 0.6.1

### Answer Factory once

- **Needs you** shows only confirmed decisions. For a policy or defect decision, open the exact question in Linear and reply once. Failed checks, holds and blocked agents stay in their own views.
- The app follows the live status from Factory 0.2.173 or later. After you reply, the job leaves **Needs you** and shows that Factory captured your reply or is processing it. If another Mac has already read your answer, the reply button is withheld.
- An ended hold no longer hides a question. Questions that are missing or changed no longer offer a reply.

### Keep Factory’s agents separate

- You can’t prompt, interrupt, rename or attach to Factory’s dispatch, merge and review loops, or to a session that is running a job.
- An agent or workspace of your own named exactly **Factory**, **Merge** or **Review** is locked too. Rename it in Herdr to use the controls again.
- A task that starts with `owner:` is refused, because Factory reads that form as your answer. Answer in Linear or your own terminal.
- Finished and blocked alerts cover independent agents only.

### Fixes

- **Check Previous Launch** stays pending if a second workspace or agent has the same launch name.
- Clicking a newer notification is no longer redirected by an older one.
- VoiceOver names the Mac, project and launch for each recovery action.

See the [screenshot gallery](https://github.com/goodwiins/swe-factory-app/blob/v0.6.1/docs/screenshots/README.md). The embedded terminal remains a preview. Simultaneous viewers, physical network interruptions, sleep, VoiceOver and notification delivery on two Macs still need testing. See the [verification notes](https://github.com/goodwiins/swe-factory-app/blob/v0.6.1/docs/agent-controls-verification.md).

## Install on an Apple silicon Mac

1. Download **SWE-Factory.dmg** below and open it.
2. Drag **SWE Factory** into **Applications**. Eject the disk image.
3. Press **⌘ Space**, type **SWE Factory**, and press **Return**.

Requires macOS 14 or later and Apple's Command Line Tools for the Python reader. If the tools are missing, run `xcode-select --install` once. This build is ad hoc signed and has no Apple notarization. If macOS asks for confirmation, review [Apple’s first-open guidance](https://support.apple.com/en-us/102445).

## Updates

Starting in 0.2.2, automatic updates are on by default. While SWE Factory is open, Sparkle checks daily, verifies the signed feed and download, and prepares the update in the background. Quit the app normally to finish installing a ready update. macOS may ask for permission.

Choose **SWE Factory → Check for Updates…** to update sooner. Turn off **SWE Factory → Install Updates Automatically** to review each update before installing it. This setting is saved separately on each Mac.

**Upgrading from 0.2.0** requires a one-time manual install. That version could not start Sparkle. Quit the app and replace it in its current folder using the download above. The same steps work for older builds without the update menu. Starting in 0.2.1, Sparkle verifies the download before extracting it and can check for updates normally.
