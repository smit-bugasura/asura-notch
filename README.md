<p align="center"><img src="Assets/Brand/asura-notch-icon.png" alt="Asura Notch icon" width="160"></p>

# Asura Notch

See your AI coding sessions in your Mac's notch, with Asura keeping you company. Approve a request, read a reply, or jump back to the right terminal without hunting for the window.

A modified version of [Open Island](https://github.com/Octane0411/open-vibe-island). Licensed under GPL v3.

<p align="center"><img src="docs/images/asura-notch-open.png" alt="The open notch with Asura, a focus timer, to-dos, music and three sessions" width="720"></p>

## What it does

- **Sessions:** see which are running, waiting or done, with the full reply.
- **Asura:** reacts to what is happening. Choose a look for each moment.
- **Your day:** to-dos from Apple Reminders, your next meeting, Apple Music or Spotify, a focus timer and a daily recap.
- **Settings:** switch every feature on or off, choose the notch width, and give each project a colour.

It works with Claude Code, Codex, Cursor, Gemini CLI, OpenCode and the other agents Open Island supports.

## Privacy

No account, analytics or automatic updates. Web images in replies are blocked. Your data stays on your Mac, unless you turn on iPhone/Watch sharing, which works over your local network. macOS asks before the app can use Reminders, Calendar or your music app.

## Build it

You need macOS 14 or later and Swift 6.2 or later.

```bash
swift test
```

```bash
zsh scripts/package-app.sh
```

The app and a zip are saved in `output/package/`. Move the app to Applications, open it, then connect your agents from its settings.

The build is not signed with an Apple Developer account, so other Macs will warn or block it the first time it is opened.

## Coming from Open Island

Quit and remove Open Island first. Both apps use the same hooks and connection, so don't run them together. Asura Notch keeps the internal `OpenIsland` names so existing hooks keep working.

## Credits and licence

The code is GPL v3: see [LICENSE](LICENSE). Thanks to Octane0411 and everyone who contributed to Open Island. The Asura artwork belongs to Bugasura and is not covered by the GPL: see [NOTICE.md](NOTICE.md).
