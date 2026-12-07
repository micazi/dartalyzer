#!/usr/bin/env bash
set -euo pipefail

# Builds the standalone native CLI bundle using Dart build hooks.
if command -v fvm >/dev/null 2>&1 && [ -f ".fvmrc" ]; then
  exec fvm dart run tool/build_cli.dart "$@"
elif command -v dart >/dev/null 2>&1; then
  exec dart run tool/build_cli.dart "$@"
else
  echo "ERROR: Neither 'fvm' nor 'dart' was found on PATH." >&2
  exit 1
fi
