# CLAUDE.md

## Project

Asura Notch — a modified version of [Open Island](https://github.com/Octane0411/open-vibe-island) (GPL v3). Native macOS companion for AI coding agents. Sits in the notch / top bar, monitors local sessions, surfaces permission and question events, and jumps back to the right terminal/IDE. Local-first, no server.

- **Target product** (closed-source baseline): https://vibeisland.app/
- **OSS reference** (design ideas only, not a spec): https://github.com/farouqaldori/claude-island

## Architecture

One Swift package (`AsuraNotch`), four targets:

- **AsuraNotchApp** — SwiftUI + AppKit shell. `AppModel` owns state.
- **AsuraNotchCore** — Models, bridge transport (Unix socket, NDJSON), hook installers, session discovery & registry.
- **AsuraNotchHooks** — CLI invoked by agent hooks. Forwards stdin payload → bridge.
- **AsuraNotchSetup** — Installer CLI for agent config files.

Data flow: `agent hook → AsuraNotchHooks (stdin) → Unix socket → BridgeServer → AppModel → UI`. On launch: registry restore → JSONL transcript discovery → reconcile with active processes → live bridge.

Requires macOS 14+, Swift 6.2.

### Folders

Files are grouped by topic, and tests mirror the sources. Big types are split into `Type+Topic.swift` extensions; put new code in the matching one.

- **App**: `App` (state), `Sessions`, `Terminal` (jump and probes), `Setup` (hook installs), `Notch` (panel and shapes), `Features`, `Views/{Notch,Sessions,Extras,Settings}`
- **Core**: `Agents/<Agent>` and `Agents/Shared`, `Bridge`, `Hooks` (shared installer code), `Sessions`, `Terminal`, `System`

Hooks run on every agent action, so keep them fast: start helper programs with `SubprocessRunner`, never Foundation's `Process` (about 67 ms per call).

## Build & run

```bash
swift build
swift test
swift run AsuraNotchApp                            # canonical dev runtime
swift build -c release --product AsuraNotchHooks
```

For Xcode: open `Package.swift`.

## Dev app (Asura Notch Dev.app)

`~/Applications/Asura Notch Dev.app` is a wrapper around the repo build, not a separate product.

- **Launch**: `zsh scripts/launch-dev-app.sh` — never just `open -na`, the bundle goes stale.
- **One-time signing**: `zsh scripts/setup-dev-signing.sh` — without this every rebuild changes cdhash and silently invalidates TCC grants (Accessibility, Automation). Required for any AX-touching feature (precision jump, keystroke/menu injection).

## Workflow

- **Never edit in the main worktree.** Use `EnterWorktree` (preferred) or `git worktree add`, branched off latest local `main`.
- Branch name matches topic: `feat/<topic>`, `fix/<topic>`. One coherent change per round.
- `main` is protected — direct push is rejected. All changes ship via PR **targeting `main`**. No chain PRs (A → B → main) — wait for the dependency to merge, then rebase.
- Conventional commit messages (`feat:`, `fix:`, `refactor:`, `docs:`, `chore:`). Never `--amend` unless asked.
- After changes: run the matching verification (`swift build` / `swift test` / manual). If no check exists, say so in the summary and still commit.
- Never `git reset --hard`, force-push, or overwrite user changes without explicit approval. If unexpected state appears, inspect — don't bulldoze.

## Scope guardrails

Current support matrix (agents / terminals / IDEs) lives in `README.md` — that's the single source of truth, keep it accurate at release time.

The project is past MVP and welcomes new ideas and creative directions, but the following stay off-limits without an explicit ask:

- Analytics or telemetry SDKs (Mixpanel etc.)
- Window-manager dependencies (`yabai` etc.)
- Claude-only assumptions that weaken the multi-agent model
- Anything that breaks local-first (remote-server dependencies, cloud-only paths)

## Release

- No release automation yet. `zsh scripts/package-app.sh` makes the app, a zip and a DMG in `output/package/`.
- Open Island names left in the code are deliberate: they find and replace hooks and status lines an old Open Island install left behind. Saved-setting keys starting `appearance.island.` stay too, or users lose their settings.
- Asura artwork is Bugasura's and is not GPL. See `NOTICE.md`.

## Conventions

- `SessionState.apply(_:)` is the single source of truth for session mutations.
- Bridge protocol: newline-delimited JSON envelopes (`BridgeCodec`).
- All models `Sendable` + `Codable`.
- Hooks **fail open** — if app/bridge is down, the agent runs unchanged.
- Native macOS APIs over cross-platform abstractions. Small end-to-end slices over speculative scaffolding.

## Key files

- `Sources/AsuraNotchApp/App/AppModel.swift` — central state, session management, bridge lifecycle
- `Sources/AsuraNotchCore/Sessions/SessionState.swift` — pure reducer
- `Sources/AsuraNotchCore/Sessions/AgentEvent.swift` — event enum driving all transitions
- `Sources/AsuraNotchCore/Bridge/BridgeTransport.swift` + `BridgeServer.swift` — socket protocol & dispatch; each agent's handlers are in `BridgeServer+<Agent>.swift`
- `Sources/AsuraNotchCore/Agents/<Agent>/` — everything for one agent: hook payloads, installer, transcripts, usage
- `Sources/AsuraNotchHooks/AsuraNotchHooksCLI.swift` — hook CLI entry
- `docs/architecture.md`, `docs/hooks.md` — design and hook reference
