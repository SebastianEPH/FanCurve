#!/bin/bash
# FAN BEAT TEST (~90 s). Checks whether a pulsing hum is "beating" between two fans
# spinning at slightly different speeds (pulse rate = speed difference in RPM / 60).
#
# Before running, explain to the listener (ear on the rear vent):
#   - The Mac will SPEAK: "La prueba empieza en 10 segundos", "Fase 1/2/3", "Fin de la prueba".
#   - Only fan speeds change; nothing electrical.
#       Fase 1: fan1 = fan2 = 1800        -> beating: NO pulse (steady hum)
#       Fase 2: 1800 vs 1920 (120 RPM)    -> beating: fast pulse, ~2 per second
#       Fase 3: 1800 vs 1860 (60 RPM)     -> beating: slow pulse, ~1 per second
#   - If the pulse does not depend on the phase, it is not beating between the fans.
# Two-fan Macs only. Needs Touch ID / password once. Fans return to macOS control after each phase.
set -uo pipefail
source "$(dirname "$0")/common.sh"
[ "$NFANS" = 2 ] || { echo "This test needs exactly 2 fans (found $NFANS)."; exit 1; }
sudo -v || exit 1
say "La prueba empieza en 10 segundos"; sleep 10
say "Fase 1"; sudo "$FANCURVED" set 1800 1800 25
say "Fase 2"; sudo "$FANCURVED" set 1800 1920 25
say "Fase 3"; sudo "$FANCURVED" set 1800 1860 25
say "Fin de la prueba"
fans_now
