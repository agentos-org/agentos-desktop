#!/usr/bin/env bash
#
# Install AgentOS "Send with AgentOS" context menu integrations for Linux.
#   - Nautilus (GNOME Files) via nautilus-python extension
#   - Dolphin  (KDE)        via Service Menu .desktop file
#
# Usage:
#   bash install_context_menu.sh          # install
#   bash install_context_menu.sh remove   # uninstall

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"

NAUTILUS_EXT_DIR="${HOME}/.local/share/nautilus-python/extensions"
DOLPHIN_SERVICE_DIR="${HOME}/.local/share/kservices5/ServiceMenus"

install_nautilus() {
    mkdir -p "$NAUTILUS_EXT_DIR"
    cp "$SCRIPT_DIR/nautilus-agentos-send.py" "$NAUTILUS_EXT_DIR/"
    echo "[OK] Nautilus extension installed to $NAUTILUS_EXT_DIR"
    echo "     Run 'nautilus -q' to restart Nautilus."
}

install_dolphin() {
    mkdir -p "$DOLPHIN_SERVICE_DIR"
    cp "$SCRIPT_DIR/agentos-nearby-send.desktop" "$DOLPHIN_SERVICE_DIR/"
    echo "[OK] Dolphin service menu installed to $DOLPHIN_SERVICE_DIR"
}

remove_nautilus() {
    rm -f "$NAUTILUS_EXT_DIR/nautilus-agentos-send.py"
    echo "[OK] Nautilus extension removed."
}

remove_dolphin() {
    rm -f "$DOLPHIN_SERVICE_DIR/agentos-nearby-send.desktop"
    echo "[OK] Dolphin service menu removed."
}

register_url_scheme() {
    local desktop_file="${HOME}/.local/share/applications/agentos-url-handler.desktop"
    mkdir -p "$(dirname "$desktop_file")"
    cat > "$desktop_file" <<'DESKTOP'
[Desktop Entry]
Type=Application
Name=AgentOS URL Handler
NoDisplay=true
Exec=agentos_desktop %u
MimeType=x-scheme-handler/agentos;
DESKTOP
    xdg-mime default agentos-url-handler.desktop x-scheme-handler/agentos 2>/dev/null || true
    update-desktop-database ~/.local/share/applications/ 2>/dev/null || true
    echo "[OK] Registered agentos:// URL scheme handler."
}

remove_url_scheme() {
    rm -f "${HOME}/.local/share/applications/agentos-url-handler.desktop"
    update-desktop-database ~/.local/share/applications/ 2>/dev/null || true
    echo "[OK] Removed agentos:// URL scheme handler."
}

if [[ "${1:-}" == "remove" ]]; then
    remove_nautilus
    remove_dolphin
    remove_url_scheme
else
    install_nautilus
    install_dolphin
    register_url_scheme
fi
