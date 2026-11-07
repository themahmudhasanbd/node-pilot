# RemoteVPS
**Your servers. In your pocket.**

A beautiful, modern Android app to manage your VPS servers via SSH — built with Flutter.

![Flutter](https://img.shields.io/badge/Flutter-3.x-blue) ![Kotlin](https://img.shields.io/badge/Android-📱-green) ![License](https://img.shields.io/badge/License-MIT-yellow)

## ✨ Features
- **Multi-server manager** — Add/edit/delete unlimited VPS profiles.
- **SSH authentication** — Password or private key (PEM) support.
- **Terminal** — Run any command on your server via SSH exec.
- **Encrypted vault** — Credentials stored in Android Keystore (never plaintext).
- **Modern dark UI** — Deep navy theme, Inter font, Lucide icons.

## 🚀 Quick Start
1. Download [RemoteVPS-v0.1.3.apk](https://www.thundernexus.com/downloads/RemoteVPS-v0.1.3.apk) and install on any Android 8+ phone.
2. Tap **+ Add Server**.
3. Fill in host/IP, port (default 22), username, and either password or PEM private key.
4. Tap the server card to open the terminal and start running commands.

## 🔒 Security
- Passwords / private keys stored in **Android Keystore** via `flutter_secure_storage` (hardware-backed when available).
- SSH transport via `dartssh2` (pure Dart, modern ciphers).
- No telemetry, no cloud, no tracking — everything stays on the device.

## 🛠 Tech Stack
| Layer | Choice |
|---|---|
| UI | Flutter + Material 3 |
| Language | Dart 3 |
| SSH | dartssh2 |
| State | Riverpod |
| Storage | Hive CE + flutter_secure_storage |
| Fonts | Inter (Google Fonts) |
| Icons | Lucide |

## 📦 Build from source
```bash
git clone <repo>
cd Remote-vps/android
flutter pub get
flutter build apk --release
# APK at build/app/outputs/flutter-apk/app-release.apk
```

## 🗺 Roadmap
- [x] Server manager
- [x] SSH terminal
- [x] Secure credential vault
- [x] Stats dashboard (CPU / RAM / disk / load)
- [ ] Process manager (list / kill)
- [ ] Systemd service manager
- [ ] SFTP file browser
- [ ] Port forwarding
- [ ] Multi-window / tablet layout
- [ ] iOS build

## 📄 License
MIT — see [LICENSE](LICENSE).

## 🤝 Contributing
PRs welcome! Open an issue first for large changes.
