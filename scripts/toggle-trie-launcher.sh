#!/usr/bin/env bash
set -euo pipefail

if ! systemctl --user is-active --quiet trie-launcher.service; then
  systemctl --user start trie-launcher.service
  sleep 0.6
fi
exec quickshell ipc -c trie-launcher call launcherWindow toggle
