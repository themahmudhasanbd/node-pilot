# Project Memory Log

## 2026-11-06 — Session Start
- Project initialized as **RemoteVPS** — Flutter Android app for SSH-based VPS management.
- User confirmed: build as polished/public-ready from day one.
- Stack locked: Flutter + dartssh2 + Riverpod + Hive + flutter_secure_storage + fl_chart + lucide_icons + google_fonts(Inter).
- Toolchain verified: Flutter 3.48.0-0.5.pre stable, Android SDK 36 working, previous Flutter app built release APK successfully on this host.
- Docs scaffolded: plan.md, visual.md, file-structure.md, database.md, design.md.

## 2026-11-06 — Phase 1 Complete
- Built working APK: debug 171MB / release 58.3MB in backup/
- Stack shipped: Flutter 3.48 + dartssh2 2.22.5 + Riverpod 3.4.3 + Hive CE 2.22 + flutter_secure_storage 10.3.4 + lucide_icons_flutter 3.1.25 + google_fonts 6.3.3
- Versions pinned: AGP 9.0.1, Kotlin 2.3.20, Java 17
- Analyzer: 0 errors
- Pub cache issue: IPv6 blackholed on VPS - pub get stalls. Workaround: hive_ce 2.22.0 manually placed in cache.
- Gradle daemon killed by earlyoom several times due to 7.6GB total RAM + 1GB available. Fix: reduced heap to 1GB, single worker.
- Docs: README.md + LICENSE (MIT) ready for public launch.
