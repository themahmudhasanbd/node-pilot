# File Structure

```
Remote-vps/
  android/           ← Flutter Android host project
  lib/               ← Dart source
    main.dart
    app.dart
    core/            ← theme, constants, utils
      theme/
      constants/
    data/            ← SSH service, credential vault, repositories
      services/
      models/
    features/
      servers/       ← connection manager UI/logic
      dashboard/     ← stats UI/logic
      terminal/      ← terminal UI/logic
      processes/     ← process manager
      services/      ← systemd service manager
    shared/          ← reusable widgets
  docs/              ← project documentation
  test/              ← Dart unit/widget tests
```
