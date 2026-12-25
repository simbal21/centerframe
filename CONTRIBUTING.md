# Contributing

**Reports from other setups are the most useful thing you can send**, also when everything works: macOS version, MacBook, monitor, and where the monitor stands.

- **Bug fixes** are welcome. For anything larger than a few lines, open an issue first.
- **New features** only if they serve the one idea in [SPEC](docs/SPEC.md) ("The idea"). Please ask before you build.
- **AI-written code** is fine, this whole app is. Say so, and say what you checked on a real Mac.

Before a pull request:

```sh
./scripts/test.sh
./scripts/check-no-network.sh
```

Rules that are not up for debate: no network code, no third-party dependencies, no window is ever lost ([DECISIONS](docs/DECISIONS.md) D2 and D7). Anything that touches hiding windows needs a look at [MACOS.md](docs/MACOS.md) §6 first.

This is a one-person project in spare time. Answers can take a few days.
