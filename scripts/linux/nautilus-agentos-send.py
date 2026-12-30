"""
Nautilus (GNOME Files) extension that adds "Send with AgentOS" to the
right-click context menu for files and directories.

Install:
  cp nautilus-agentos-send.py ~/.local/share/nautilus-python/extensions/
  nautilus -q   # restart Nautilus

Requires: python3-nautilus  (apt install python3-nautilus)
"""

import base64
import json
import locale
import subprocess
import os

from gi.repository import Nautilus, GObject

_LABELS = {
    "zh": "\u901a\u8fc7 AgentOS \u53d1\u9001",
}
_DEFAULT_LABEL = "Send with AgentOS"


def _get_label():
    lang = locale.getdefaultlocale()[0] or ""
    primary = lang.split("_")[0].lower()
    return _LABELS.get(primary, _DEFAULT_LABEL)


def _find_agentos_binary():
    """Locate the agentos_desktop binary."""
    candidates = [
        os.path.expanduser("~/.local/bin/agentos_desktop"),
        "/usr/local/bin/agentos_desktop",
        "/usr/bin/agentos_desktop",
        "/opt/agentos-desktop/agentos_desktop",
        "/snap/agentos-desktop/current/agentos_desktop",
    ]
    for path in candidates:
        if os.path.isfile(path) and os.access(path, os.X_OK):
            return path
    return None


class AgentOSSendExtension(GObject.GObject, Nautilus.MenuProvider):
    def get_file_items(self, *args):
        # Nautilus 43+ passes (files,) directly; older versions pass (window, files).
        files = args[-1] if args else []
        if not files:
            return []

        paths = [f.get_location().get_path() for f in files if f.get_location()]
        paths = [p for p in paths if p]
        if not paths:
            return []

        item = Nautilus.MenuItem(
            name="AgentOSSend::send",
            label=_get_label(),
            tip="Send selected files/folders via AgentOS Nearby Transfer",
        )
        item.connect("activate", self._on_activate, paths)
        return [item]

    def get_background_items(self, *args):
        return []

    def _on_activate(self, menu_item, paths):
        json_str = json.dumps(paths, ensure_ascii=False)
        b64 = base64.b64encode(json_str.encode("utf-8")).decode("ascii")
        url = f"agentos://nearby-send?files={b64}"

        binary = _find_agentos_binary()
        if binary:
            subprocess.Popen([binary, url], start_new_session=True)
        else:
            subprocess.Popen(["xdg-open", url], start_new_session=True)
