#!/usr/bin/env bash
# Plays each sound with its name so you can pick one.
cd "$(dirname "$0")"
for f in [0-9]*.wav; do echo "▶ ${f%.wav}"; pw-play "$f"; sleep 0.5; done
