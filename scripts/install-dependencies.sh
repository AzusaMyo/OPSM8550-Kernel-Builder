#!/usr/bin/env bash
# Use only Ubuntu's signed package sources on hosted Ubuntu 24.04 runners.
set -euo pipefail

missing=()
for package in "$@"; do
  if [[ "$package" == shellcheck ]] && command -v shellcheck >/dev/null; then
    continue
  fi
  if [[ "$(dpkg-query -W -f='${db:Status-Status}' "$package" 2>/dev/null || true)" != installed ]]; then
    missing+=("$package")
  fi
done
(( ${#missing[@]} )) || exit 0

sources=/etc/apt/sources.list.d/ubuntu.sources
if [[ ! -s "$sources" ]]; then
  sources=/etc/apt/sources.list
  test -s "$sources" || { echo "::error::Ubuntu package sources unavailable"; exit 1; }
fi
apt=(sudo apt-get -o "Dir::Etc::sourcelist=$sources" -o Dir::Etc::sourceparts=-
  -o Acquire::Retries=3 -o APT::Update::Error-Mode=any -o APT::Get::List-Cleanup=0)
"${apt[@]}" update -qq
"${apt[@]}" install -y --no-install-recommends "${missing[@]}"
