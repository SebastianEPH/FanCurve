# Shared helpers for the listening tests. Sourced, not run.
# Uses the freshly built daemon binary (only its one-shot "set" command, never "run").
cd "$(dirname "${BASH_SOURCE[0]}")/../.."
FANCURVED="${FANCURVED:-$PWD/.build/release/fancurved}"
SMCPROBE="$PWD/.build/release/smcprobe"
[ -x "$FANCURVED" ] && [ -x "$SMCPROBE" ] || swift build -c release >/dev/null
NFANS=$("$SMCPROBE" | awk '/^  FNum /{print int($4)}')
# "rpm rpm ..." with the same value for every fan.
same_rpm() { local out=""; for _ in $(seq "$NFANS"); do out+="$1 "; done; echo "$out"; }
fans_now() { "$SMCPROBE" | awk '/^  F[0-9](md|Md|Ac) /{printf "%s=%s ", $1, $4}'; echo; }
