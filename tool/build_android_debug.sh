#!/usr/bin/env bash
# Build and preserve an identifiable local QA artifact.
set -euo pipefail
cd "$(dirname "$0")/.."
version=$(sed -n 's/^version: *\([^[:space:]]*\).*/\1/p' pubspec.yaml)
if [[ -z "$version" ]]; then
  echo 'Missing version in pubspec.yaml' >&2
  exit 1
fi
flutter build apk --debug --no-pub
mkdir -p build/artifacts
artifact="build/artifacts/Meconomics-${version}-debug.apk"
cp build/app/outputs/flutter-apk/app-debug.apk "$artifact"
echo "$artifact"
