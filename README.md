# Node Pilot
**Your servers. In your pocket.**

A beautiful, modern Android app to manage your VPS servers via SSH — built with Flutter.

[![GitHub stars](https://img.shields.io/github/stars/themahmudhasanbd/node-pilot?style=social)](https://github.com/themahmudhasanbd/node-pilot) ![Flutter](https://img.shields.io/badge/Flutter-3.x-blue) ![Android](https://img.shields.io/badge/Android-8%2B-green) ![License](https://img.shields.io/badge/License-MIT-yellow)

**⭐ If you like it, please [star this repo](https://github.com/themahmudhasanbd/node-pilot) — it helps more server owners find it.**

📲 **Download the beta:** [NodePilot-v0.6.0-beta.apk](https://nodepilot.mahmudhasan.pro/download/app.apk) (64.7 MB, Android 8+) — or read the [docs](https://nodepilot.mahmudhasan.pro/#docs) and see the [website](https://nodepilot.mahmudhasan.pro).

> **Beta note (v0.6.0):** the beta ships Fleet, Terminal, Live stats, Files (SFTP), 1-click provisioning, and the encrypted vault. Cloud Desktop (VNC) was removed from the app screen in v0.6.0 at the owner's request — the backend code stays in the repo and the screen returns in a later release.

## ✨ Features
- **Biometric & PIN App Lock (Hardened)** — Hardware-backed Fingerprint / Face Unlock / 4-digit PIN protection via `local_auth` and Android Keystore to safeguard sensitive server credentials. Powered by `Theme.AppCompat` and `FlutterFragmentActivity` for 100% Android compatibility.
- **Smart VNC Detection & Advanced Controls** — Automatically scans and connects to existing user VNC servers (e.g. port 5999, 5901) without overriding existing configs. Includes comprehensive VNC Settings (Fit vs 1:1 pixel scaling, mouse modes, text injection, Ctrl+Alt+Del).
- **Auto-Open Soft Keyboard on Tap** — Tapping anywhere on the VNC canvas or window input boxes automatically summons the Android keyboard with zero friction.
- **Floating Function Key & Shortcut Bar** — Sits directly above the Android soft keyboard for BOTH Terminal and VNC: F1 through F12 function keys, sticky Ctrl/Alt/Shift modifiers, Esc, Tab, arrows, symbols, and paste.
- **Ongoing Foreground Session Notifications** — Shows a persistent Android system notification when a terminal session is active, preventing background socket termination and keeping tmux sessions alive.
- **Termux-style Persistent Terminal** — Interactive PTY shell with tmux auto-attach (never lose running tasks on network drops), sticky `CTRL` & `ALT` modifier keys, pinch-to-zoom font scaling, and complete extra keys bar.
- **RVNC-style Cloud Desktop (VNC)** — Full graphical desktop environment rendered natively on your phone.
- **100% Private SSH Tunneling** — VNC server binds strictly to remote loopback (zero public ports open to internet). All desktop traffic is encrypted inside an internal SSH local port forward.
- **1-Click Server Provisioning** — Automatically installs and configures tmux, lightweight desktop, and TigerVNC with hardware-backed encryption directly from the app.
- **Encrypted vault** — Credentials, private keys, and VNC tokens stored in Android Keystore (never plaintext).
- **Modern dark UI** — Deep navy theme, Inter font, Lucide icons.

## 🚀 Quick Start
1. Download [NodePilot-v0.6.0-beta.apk](https://nodepilot.mahmudhasan.pro/download/app.apk) (or [latest](https://nodepilot.mahmudhasan.pro/download/app.apk)) and install on any Android 8+ phone.
2. Tap **+ Add Server**.
3. Fill in host/IP, port (default 22), username, and either password or PEM private key.
4. Tap the server card:
   - Use the **Terminal** tab for persistent CLI tasks.
   - Tap **Setup** to provision Cloud Desktop & VNC in 60 seconds.
   - Switch to the **Desktop** tab for full GUI control!

## 🔒 Security
- Passwords / private keys / VNC tokens stored in **Android Keystore** via `flutter_secure_storage` (hardware-backed when available).
- SSH transport & local port forwarding via `dartssh2` (pure Dart, modern ciphers).
- VNC server is completely inaccessible from the outside internet (`127.0.0.1` loopback only).
- No telemetry, no cloud relay, no tracking — everything stays on the device.

## 🛠️ Tech Stack
| Layer | Choice |
|---|---|
| UI | Flutter + Material 3 |
| Language | Dart 3 |
| SSH & Tunneling | dartssh2 |
| VNC / RFB | flutter_rfb / dart_rfb |
| Terminal | xterm.dart |
| State | Riverpod |
| Storage | Hive CE + flutter_secure_storage |
| Fonts | Inter (Google Fonts) |
| Icons | Lucide |

## 📦 Build from source
```bash
git clone https://github.com/themahmudhasanbd/node-pilot.git
cd node-pilot/android
flutter pub get
flutter build apk --release
# APK at build/app/outputs/flutter-apk/app-release.apk
```

## 🗺️ Roadmap
- [x] Server manager
- [x] SSH terminal (Termux style with auto-attach)
- [x] Secure credential vault
- [x] Stats dashboard (CPU / RAM / disk / load)
- [x] SFTP file browser
- [x] 1-Click Server Provisioning Script (`setup-remotevps.sh`)
- [x] Secure VNC Cloud Desktop (bVNC / RVNC style)
- [x] Local Port Forwarding & SSH Tunneling
- [ ] Cloud Desktop (VNC) screen — returning in a later release (removed from the v0.6.0 app screen)
- [ ] Process manager (list / kill)
- [ ] Systemd service manager
- [ ] Multi-window / tablet layout
- [ ] iOS build

## 🤝 Contributing
Issues and pull requests are welcome. Please star the repo if it helps you — and open an issue before a big change so we can agree on the direction first.

## 📄 License
MIT — see [LICENSE](LICENSE).
