# Hineni Native iOS App (`xtool` + SwiftPM)

Pure native SwiftUI iOS client for **FLC Check-In (Hineni)**, built using [xtool](https://xtool.sh) and Swift Package Manager on Linux / Windows (WSL) / macOS.

## Prerequisites

1. `xtool` (`xtool 1.25.1+`) and Swift 6.4+ installed in WSL (`Ubuntu-24.04`).
2. Signed in to Apple Developer Services (`xtool auth status`).
3. Download **Xcode.xip** from <https://developer.apple.com/download/all/?q=Xcode> (requires Apple ID login and license acceptance).

## One-time Darwin SDK Setup (WSL)

```bash
xtool sdk install /mnt/c/Users/<you>/Downloads/Xcode_27.1.xip --slim
xtool sdk status
```

## Generate Config from `.env` / `.env.mobile`

`GeneratedConfig.swift` is gitignored so Supabase keys are never committed. Generate it before building:

```bash
cd ios-native
bash scripts/sync-config.sh
```

## Run Unit Tests (Works on Linux without Darwin SDK)

```bash
cd ios-native
swift test --filter HineniCoreTests
```

## Build, Sign & Install on iPhone

```bash
cd ios-native
bash scripts/sync-config.sh

# Build signed .ipa for sideload / AltStore / SideStore / xtool install
xtool dev build --configuration release --sign --ipa

# Or build and run directly on a USB-connected iPhone (with usbipd or iTunes relay)
xtool dev
```

## Member Directory & Direct Neo4j Proxy

The app never embeds Neo4j credentials. `MemberDirectoryService` queries:
1. `POST $VITE_API_ORIGIN/api/neo4j-members` (authenticated with the user's FLC Bearer JWT) when `NEO4J_URI`, `NEO4J_USER`, and `NEO4J_PASSWORD` are configured on Vercel.
2. Canonical Supabase tables (`graph_churches`, `graph_members`, `graph_servant_edges`) for fast read-through search and hierarchy checks.
3. `POST $VITE_API_ORIGIN/flc-graphql` as automatic fallback.
