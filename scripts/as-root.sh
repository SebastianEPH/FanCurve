# Sourced by install.sh / uninstall.sh.
# as_root <script> [args...]: runs a script as root, asking for Touch ID through sudo
# (needs `auth sufficient pam_tid.so` in /etc/pam.d/sudo_local). If sudo cannot
# authenticate (no Touch ID and no terminal for the password), falls back to the
# macOS administrator password dialog.
as_root() {
    if sudo -v 2>/dev/null; then
        sudo "$@"
        return
    fi
    echo "Touch ID not available: asking with the macOS password dialog..."
    osascript - "$@" <<'APPLESCRIPT'
on run argv
    set cmd to ""
    repeat with arg in argv
        set cmd to cmd & quoted form of (arg as text) & " "
    end repeat
    do shell script cmd with administrator privileges with prompt "FanCurve necesita permisos de administrador."
end run
APPLESCRIPT
}
