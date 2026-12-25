#!/bin/bash
# Version number: 1.0.<number of commits>, the same locally and in GitHub Actions.
cd "$(dirname "$0")/.."
echo "1.0.$(git rev-list --count HEAD 2>/dev/null || echo 0)"
