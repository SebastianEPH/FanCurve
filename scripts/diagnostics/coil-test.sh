#!/bin/bash
# COIL WHINE TEST (~90 s). Tells coil whine apart from fan noise.
#
# Before running, explain to the listener (they cannot see the screen, ear on the rear vent):
#   - The Mac will SPEAK: "La prueba empieza en 10 segundos", "Fase 1/2/3", "Fin de la prueba".
#   - All fans are held at the SAME fixed speed the whole time, so fans cannot be what changes.
#   - Only the processor load changes. Listen to YOUR usual sound and say whether it changes:
#       Fase 1 (20 s): no extra load            -> the usual sound (reference)
#       Fase 2 (24 s): 1 s full load / 1 s rest -> coil whine follows that on/off rhythm
#       Fase 3 (20 s): constant full load       -> coil whine turns steady or disappears
#   - Result "it changed with the load" = coil whine (normal). "Never changed" = not the coils.
# Needs Touch ID / password once (sudo). Fans return to macOS control at the end.
set -uo pipefail
source "$(dirname "$0")/common.sh"
RPM="${RPM:-1800}"
N=$(sysctl -n hw.ncpu)
pids=()
stop_load() { [ ${#pids[@]} -gt 0 ] && kill "${pids[@]}" 2>/dev/null; pids=(); }
start_load() { for _ in $(seq "$N"); do yes >/dev/null & pids+=($!); done; }
trap stop_load EXIT

sudo -v || exit 1
sudo "$FANCURVED" set $(same_rpm "$RPM") 90 & FANPID=$!
say "La prueba empieza en 10 segundos"; sleep 10
say "Fase 1"; echo "$(date +%T) fase 1: sin carga extra";           sleep 20
say "Fase 2"; echo "$(date +%T) fase 2: 1 s carga / 1 s descanso"
for _ in $(seq 12); do start_load; sleep 1; stop_load; sleep 1; done
say "Fase 3"; echo "$(date +%T) fase 3: carga continua ($N hilos)"; start_load; sleep 20; stop_load
say "Fin de la prueba"; echo "$(date +%T) fin"
wait "$FANPID"
fans_now
