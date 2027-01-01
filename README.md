<p align="center"><img src="Assets/Brand/asura-notch-icon.png" alt="Asura Notch icon" width="160"></p>

# Asura Notch

See your Claude Code, Codex and Cursor sessions in your Mac's notch, with Asura keeping you company. Approve a request, read a reply, or jump back to the right terminal without hunting for the window.

**[See it and try it on the website](https://smit-bugasura.github.io/asura-notch/)**

A modified version of [Open Island](https://github.com/Octane0411/open-vibe-island). Licensed under GPL v3.

<p align="center"><img src="docs/images/asura-notch-open.png" alt="The open notch with Asura, to-dos, music and three sessions" width="720"></p>

<p align="center">
  <img src="docs/images/asura-notch-permission.png" alt="A request with the changed lines and buttons to deny or allow it" width="440">
  <img src="docs/images/asura-notch-asura.png" alt="The Settings page with Asura and his look for every moment" width="400">
</p>

## Install

You need a Mac with Apple silicon (M1 or later) and macOS 14 or later. A notch is not required.

1. Download **Asura-Notch.dmg** from the [latest release](https://github.com/smit-bugasura/asura-notch/releases/latest).
2. Open it and drag Asura Notch into Applications.
3. Open Asura Notch. The first time, macOS will say it can't check the app, because it isn't signed with a paid Apple Developer account. Click **Done**.
4. Open **System Settings → Privacy & Security**, scroll down and click **Open Anyway**. You only do this once per version.

Then open Settings → Setup and turn on the coding agents you use. Asura Notch adds its hooks to that agent's settings file, and you can remove them on the same page.

## What it does

- **One look is enough:** the closed notch shows Asura's face and one sign: working, needs you, or done.
- **Sessions:** see which are running, waiting or done, under the same name as in Claude, with what each one is doing in plain words, how long it has worked, its project's icon and the full reply. Older ones shrink to one line.
- **Asura's crew:** the helpers a session started stay in its own row, each as a small Asura doing its job. For Claude Code and T3 Code.
- **Trail:** open a session to see the steps Claude took, a failed one in red, with its branch and a link to its pull request. For Claude Code.
- **Messages:** write to a session from the notch. It goes straight to T3 Code, tmux, Ghostty, iTerm and Terminal, or to a Claude session that is open nowhere. Elsewhere the text is copied and the chat opens, so you only paste. If your limit is used up, it waits and goes out when the limit is back.
- **Goals:** the steps a session set itself, and which one it is on.
- **Still waiting:** a request you missed comes back once after 2 minutes.
- **Focus without noise:** during the focus timer only requests open the notch. What finished is shown when the time is over.
- **Changed lines (off by default):** how many lines a session added and removed.
- **Chat memory:** a small ring in the session's row fills up until Claude shortens the chat.
- **Asura:** reacts to what is happening. He reads while your agent works, looks around while it searches, and follows your pointer. Choose a look for each moment.
- **Check before you allow:** the added and removed lines of an edit, and Claude's whole plan, right in the notch. ⌘Y allows, ⌘N denies and ⌘1–4 picks an answer. Waiting requests come back if the app restarts within 2 minutes.
- **Your limits:** a short alert when a limit is nearly used, used up or reset, and an optional percentage on the closed notch.
- **Fuse:** burns under Asura when a limit would run out before it resets, and tells you once.
- **Treasure:** if you pay for Claude by use, with an API key or a cloud provider, what it costs at API prices, as a stack of coins for each of the last 30 days. An estimate, not a bill. On a Claude plan it stays hidden.
- **Hide in full screen (off by default):** during a film the notch stays out of sight, and Asura looks in only when a session needs you.
- **Same-file warning (off by default):** know at once when two sessions change the same file, before one undoes the other's work. For Claude Code and Cursor.
- **Background tasks (off by default):** see, open and stop the commands Claude left running.
- **Short messages (off by default):** the charge when you plug in, unplug or run low, and your headphones' name when they connect.
- **File shelf (off by default):** drag files onto the notch and drag them out again where you need them. The originals never move.
- **Clipboard history (off by default):** the last 10 texts you copied, one click away.
- **Your day:** to-dos from Apple Reminders, your next meeting, Apple Music or Spotify (swipe with two fingers to skip a song, if you switch it on), a focus timer and a daily recap.
- **Your style:** black, graphite or Glass (macOS 26 and later), and your own sounds.
- **Lid closed, work goes on:** click the cup in the open notch and a working session keeps going when you close your MacBook. The Mac sleeps 3 minutes after the work ends, below 20% battery or when it gets too hot. No password needed. Never put it in a bag while this is on. macOS has no official setting for this, so an update could break it.
- **Out of the way:** no Dock icon. Open Settings with the gear in the open notch, or by opening the app again.
- **Settings:** switch every feature on or off, choose the notch width, and give each project an icon and a colour.

It works with Claude Code, Codex, Cursor, Gemini CLI, OpenCode and the other agents Open Island supports.

## Privacy

No account, analytics or automatic updates. Web images in replies are blocked. Your data stays on your Mac: the app opens no network connections of its own. macOS asks before the app can use Reminders, Calendar or your music app. To show a session's name, the hook helper reads it from the end of Claude's own log of that session. To show your Claude limits, the app reads the last usage numbers Claude saved in `~/.claude.json`. To know whether you pay by use or have a plan, it looks there and in Claude's `settings.json` for the kind of account and whether an API key is set, and the hook helper tells it whether a session was started with one. The key itself is never kept or passed on. While the notch is open, it reads the logs Claude keeps of your chats and their helpers on your Mac, for the trail, the crew, the branch and the chat memory; nothing from them is stored. For the treasure it reads the token counts in those logs and keeps one sum per day and model in the app's folder, with short codes of the answers it counted. To find out who started a T3 Code helper, it looks that up in T3 Code's own database, which it never changes. Each of these has its own switch in Settings → Features. To show project icons, it looks for an icon file in the project once a day and copies it to the app's folder on your Mac. Turn that off in Settings → Features → Project icons. Clipboard history, if you switch it on, stays in memory only and skips everything a password manager marks as hidden.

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
