# RemoteVPS
**Your servers. In your pocket.**

A beautiful, modern Android app to manage your VPS servers via SSH and VNC Cloud Desktop — built with Flutter.

![Flutter](https://img.shields.io/badge/Flutter-3.x-blue) ![Kotlin](https://img.shields.io/badge/Android-📱-green) ![License](https://img.shields.io/badge/License-MIT-yellow)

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
1. Download [RemoteVPS-v0.1.7.apk](https://www.thundernexus.com/downloads/RemoteVPS-v0.1.7.apk) (or [latest](https://www.thundernexus.com/downloads/RemoteVPS-latest.apk)) and install on any Android 8+ phone.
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

## 🛠 Tech Stack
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
git clone https://github.com/themahmudhasanbd/RemoteVPS.git
cd RemoteVPS/android
flutter pub get
flutter build apk --release
# APK at build/app/outputs/flutter-apk/app-release.apk
```

## 🗺 Roadmap
- [x] Server manager
- [x] SSH terminal (Termux style with auto-attach)
- [x] Secure credential vault
- [x] Stats dashboard (CPU / RAM / disk / load)
- [x] 1-Click Server Provisioning Script (`setup-remotevps.sh`)
- [x] Secure VNC Cloud Desktop (bVNC / RVNC style)
- [x] Local Port Forwarding & SSH Tunneling
- [ ] Process manager (list / kill)
- [ ] Systemd service manager
- [ ] SFTP file browser
- [ ] Multi-window / tablet layout
- [ ] iOS build

## 📄 License
MIT — see [LICENSE](LICENSE).
