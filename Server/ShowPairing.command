#!/bin/zsh
set -eu
umask 077
ulimit -c 0
cd "$(dirname "$0")"
exec /usr/bin/xcrun swift -swift-version 5 ShowPairing.swift "$@"
