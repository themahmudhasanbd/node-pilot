# RemoteVPS — Project Plan

**Last updated**: 2026-11-06
**Status**: Phase 1 in progress

## Goal
A polished, public-ready Android app to manage remote VPS servers via SSH from a phone. Designed for personal use now, and open-source/community use later.

## Target Users
- Primary: Samir (owner) managing personal VPS fleet.
- Secondary (future): Developers & sysadmins wanting a lightweight VPS control app.

## Core Value Props
- Zero agent install — connect instantly with just SSH creds/key.
- Monitor, command, control VPS from phone.
- Modern dark-first UI, multiple server profiles.

## Tech Stack (Final Decision)
- **Framework**: Flutter 3.48 stable (proven toolchain on this host, hot reload, fast iterations)
- **SSH library**: `dartssh2` (pure Dart, no NDK/native deps, active community)
- **State management**: `Riverpod` (idiomatic, testable)
- **Local storage**: `Hive` (encrypted credential vault) + `flutter_secure_storage`
- **Charts**: `fl_chart`
- **Icons**: `lucide_icons` (no emoji icons per global rules)
- **Language**: Dart ≥ 3.8, null-safe

## MVP Feature List (Phase 1)
1. **Connection Manager** — add/edit/delete VPS profiles (host, port, user, password OR private key).
2. **SSH Terminal** — basic read-only terminal to run single commands via SSH exec channel.
3. **Stats Dashboard** — CPU %, RAM usage, disk usage, uptime, load average via one SSH exec pulling `/proc` data.
4. **Process Manager** — list top processes, kill by PID.
5. **Service Manager** — list & restart systemd services.

## Out of Scope (Phase 1)
- SFTP file browser (Phase 2)
- Package manager (`apt install/remove`) (Phase 2)
- Port forwarding / tunneling (Phase 3)
- Multi-device sync / cloud (Phase 3)

## Phases
- **Phase 1 — Foundation**: Project scaffold, deps, theme system, connection manager UI, SSH service layer, secure credential vault.
- **Phase 2 — Core Features**: Terminal, stats dashboard, process/service manager.
- **Phase 3 — Polish**: Animations, empty states, error UX, pull-to-refresh, favorites.
- **Phase 4 — Release**: Icon, splash screen, signed release APK, Play Store readiness, docs/README for public launch.

## Public-Readiness Requirements
- MIT License
- README with screenshots + setup instructions
- CONTRIBUTING.md
- Clean code (lint-clean), no proprietary lock-ins
-(playstore/publish-ready APK)

## Design Direction
- Dark-first, deep navy/charcoal base
- Indigo/Cyan primary action color (trust + tech feel)
- Rounded cards (16px radius), softly elevated
- Lucide icons only, no emoji
- Tap targets ≥ 48dp, mobile-first 390px baseline

