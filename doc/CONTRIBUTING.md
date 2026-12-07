# Contributing to Dartalyzer

Contributions are welcome via Pull Requests!

## Prerequisites

- **Dart SDK:** `^3.13.4` (local development uses [FVM](https://fvm.app/) pinned in `.fvmrc`, or use system `dart`).

## Pull Request Workflow

1. Fork the repository and create a branch from `master`.
2. Make your changes and add/update tests under `test/`.
3. Verify formatting, static analysis, and tests before opening a Pull Request:

```sh
dart format --output=none --set-exit-if-changed .
dart analyze --fatal-infos
dart test
```

4. Open a Pull Request with a Conventional Commit title (e.g., `feat(cli): add output flag`, `fix: handle empty pubspec`).
   - Supported types: `feat`, `fix`, `docs`, `style`, `refactor`, `perf`, `test`, `build`, `ci`, `chore`, `revert`.

## License

By contributing, you agree that your contributions will be licensed under the [MIT License](../LICENSE).
