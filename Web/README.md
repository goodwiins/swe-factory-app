# SWE Factory web monitor

Follow Active Jobs, Needs You, pull requests, CI checks and Herdr agents from a phone, tablet or browser. Switch between the list and board, search for a ticket and filter by Mac. The Macs view keeps memory and agents separate for each computer. The monitor is read-only. Use the Mac app for agent input and attachment.

[Phone, tablet and desktop screenshots](../docs/screenshots/README.md#web-monitor)

## Try the sample

From the repository root on a Mac with macOS 14+, Swift 6 Command Line Tools, Node 24 and npm, run the following.

```sh
npm ci --prefix Web
Web/build.sh
/usr/bin/python3 -ISB Web/server.py --demo
```

Open [the local monitor](http://127.0.0.1:9475/). This mode uses two fictional Macs and eight jobs. It never invokes the probe. Stop it with Control-C.

## Monitor your Macs

Choose a host Mac that stays awake. The web monitor runs independently of the installed desktop app. Keep its terminal open. Start with local access on the host and add an optional [trusted SSH alias](../README.md#connect-a-mac) for each other Mac.

```sh
/usr/bin/python3 -ISB Web/server.py --live --mac macbook
```

Omit `--mac macbook` to read just the host. Repeat `--mac` for more Macs. The target list is fixed at startup. The web monitor does not import desktop preferences or install software on remote Macs.

Open [the local monitor](http://127.0.0.1:9475/) on that Mac. Enter the key printed in the private terminal. Each start creates a new key and invalidates previous sessions. The browser cookie lasts up to seven days. Stop and restart the monitor to revoke access for all clients.

## Install on a phone or tablet

Use a private [Tailscale Serve](https://tailscale.com/docs/features/tailscale-serve) HTTPS origin dedicated to the monitor. Check that your tailnet rules allow your own devices, HTTPS is enabled and the host's Serve root is unused. The phone needs to be signed into Tailscale as the specified user. Tagged devices lack the required user identity.

1. Stop the local monitor. Substitute the host Mac's full Tailscale DNS name, your Tailscale login and your trusted SSH alias in the example.

   ```sh
   /usr/bin/python3 -ISB Web/server.py --live --mac macbook \
     --host mini.example.ts.net --user me@example.com
   ```

2. In a second terminal on the host, run `tailscale serve http://127.0.0.1:9475`. Keep it in the foreground. Use only Serve with its identity headers. Keep the Factory dashboard on port 9417 private and leave public Funnel disabled.
3. Open the HTTPS address printed by Serve. On iPhone or iPad, use Safari's **Share → Add to Home Screen**. On Android, use the browser's **Install app** or **Add to Home screen** action. Launch the installed app and enter the key there. The installed app can have separate storage from the browser.
4. Stop both foreground commands with Control-C when finished. If access fails, check the exact hostname, signed-in user and the current key. Remote mode rejects requests sent directly to the loopback URL.

### Running alongside an existing HTTPS service

Keep the existing service on port 443. Choose a free HTTPS port and include it in the exact host name. For example, start the monitor with the following command and run `tailscale serve --https=8443 http://127.0.0.1:9476` in another terminal.

```sh
/usr/bin/python3 -ISB Web/server.py --live --mac macbook --port 9476 \
  --host mini.example.ts.net:8443 --user me@example.com
```

The extra access key is the default. On a trusted single-user host, adding `--serve-identity` lets a login service run without a terminal. In that mode the configured Tailscale account can open the monitor directly on any of its permitted devices. It requires the exact hostname and the [user login header supplied by Serve](https://tailscale.com/docs/features/tailscale-serve#identity-headers) on every request. It trusts local processes on the host, which can supply headers directly to a loopback service. Keep the key on shared machines. Never forward the loopback port using an untrusted proxy.

## Reading the board

**Needs you** shows current owner decisions. Open a policy or defect question
in Linear and choose **Reply** under Factory’s question once. You can also use
the interactive Claude Code dialog on the job’s Mac. Factory handles confirmation
and label cleanup. The monitor drops the link when the connection goes stale
or the answer is recorded. Sensitive decisions, extra grants and waivers stay
in the owner’s terminal. [See the one-reply flow](../README.md#answer-a-decision-once).

A live job with a free lease and no linked agent waits for work. An open PR can also be waiting without an agent. Missing or stale readings stay unconfirmed. In the combined queue, a home Mac can report a free lease while another Mac reports the same job as remote. When the verified identities and other evidence agree, the monitor keeps one complete record, preserving available CI failures. Differences in known checks, missing identity and conflicting phases can leave separate rows.

## What the monitor shares

- The Swift reader uses the same snapshot command, SSH restrictions, 15-second polling schedule, backoff and shared-job reconciliation as the native app. A failed poll or a 45-second-old reading marks a Mac offline. A job may have a cached dashboard record while Herdr still reports a live worker.
- The Python service binds only to loopback. It checks the host and request origin, checks the Serve user in remote mode and requires a session for the live event stream unless Serve identity mode is explicitly selected. Browser requests cannot choose a probe command, path or SSH target.
- Clients see job titles, issue and PR references, decision status, confirmed question links, check summaries, dependency IDs, agent names and states, hostnames and memory. Treat that information as private. The feed excludes raw records, question and answer text, control proofs, SSH destinations and terminal contents.
- Server-sent events update an open page. When disconnected, the page marks its in-memory readings stale. An offline reload shows only a reconnect screen. The service worker does not cache job data. This version has no background push notifications.

## Verify with sample data

After the build, run the following from the repository root. Browser tests start their own demo on loopback port 19683.

```sh
/usr/bin/python3 -ISB Web/tests/server_test.py -v
cd Web
npx playwright install --only-shell chromium webkit
npm test
```

Use `GALLERY=1 npm test` in `Web` to regenerate the three sample screenshots. The server tests use a temporary fake reader, simulated Serve headers and loopback HTTP. Browser tests cover WebKit at phone and tablet sizes and Chromium on desktop. Real Tailscale routing and installation on a physical phone require separate checks.
