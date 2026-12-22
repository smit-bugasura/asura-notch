<p align="center"><img src="Assets/Brand/asura-notch-icon.png" alt="Asura Notch icon" width="160"></p>

# Asura Notch

See your AI coding sessions in your Mac's notch, with Asura keeping you company. Approve a request, read a reply, or jump back to the right terminal without hunting for the window.

A modified version of [Open Island](https://github.com/Octane0411/open-vibe-island). Licensed under GPL v3.

<p align="center"><img src="docs/images/asura-notch-open.png" alt="The open notch with Asura, a focus timer, to-dos, music and three sessions" width="720"></p>

## Install

You need a Mac with Apple silicon (M1 or later) and macOS 14 or later. A notch is not required.

1. Download **Asura-Notch.dmg** from the [latest release](https://github.com/smit-bugasura/asura-notch/releases/latest).
2. Open it and drag Asura Notch into Applications.
3. Open Asura Notch. The first time, macOS will say it can't check the app, because it isn't signed with a paid Apple Developer account. Click **Done**.
4. Open **System Settings → Privacy & Security**, scroll down and click **Open Anyway**. You only do this once per version.

Then open Settings → Setup and turn on the coding agents you use. Asura Notch adds its hooks to that agent's settings file, and you can remove them on the same page.

## What it does

- **Sessions:** see which are running, waiting or done, with the full reply.
- **Asura:** reacts to what is happening. Choose a look for each moment.
- **Your day:** to-dos from Apple Reminders, your next meeting, Apple Music or Spotify, a focus timer and a daily recap.
- **Settings:** switch every feature on or off, choose the notch width, and give each project a colour.

It works with Claude Code, Codex, Cursor, Gemini CLI, OpenCode and the other agents Open Island supports.

## Privacy

No account, analytics or automatic updates. Web images in replies are blocked. Your data stays on your Mac: the app opens no network connections of its own. macOS asks before the app can use Reminders, Calendar or your music app.

## Build it

You need macOS 14 or later and Swift 6.2 or later.

```bash
swift test
```

```bash
zsh scripts/package-app.sh
```

The app, a zip and a DMG are saved in `output/package/`.

## Coming from Open Island

Quit and remove Open Island first, so the two don't both answer the same agents. When Asura Notch starts, it moves Claude Code and Codex hooks and the Claude status line over by itself. For other agents, open Settings → Setup and install them again.

## Credits and licence

The code is GPL v3: see [LICENSE](LICENSE). Thanks to Octane0411 and everyone who contributed to Open Island. The Asura artwork belongs to Bugasura and is not covered by the GPL: see [NOTICE.md](NOTICE.md).
