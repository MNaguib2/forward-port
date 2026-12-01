# Local patch of flutter_pty 0.4.2

Upstream: https://github.com/TerminalStudio/flutter_pty (MIT, see LICENSE).

Changed only `src/flutter_pty_win.c`:

* `build_command` — upstream wrote the executable twice (it is already
  `arguments[0]`), joined arguments without quoting, and cast each UTF-8 byte
  to a `WCHAR`. It now quotes every argument per the `CommandLineToArgvW`
  rules and converts UTF-8 to UTF-16, so `ssh.exe` receives exactly the argv
  the app built (user names and key paths with spaces or non-ASCII text).
* `build_environment` — converts UTF-8 instead of truncating.

The `example/`, `android/` and `ios/` folders were dropped (unused).
