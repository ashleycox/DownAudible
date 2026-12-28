"""Desktop-specific paths, labels and services for the shared wx application."""

import os
import sys
import tempfile
from hashlib import sha256
from pathlib import Path

from .localization import tr


LINUX = sys.platform == "linux"
TRASH = "Trash" if LINUX else "Recycle Bin"
FILE_MANAGER = "File Manager" if LINUX else "File Explorer"
VAULT = "desktop keyring" if LINUX else "Windows account"
SEPARATOR = "forward slash" if LINUX else "backslash"


def xdg_path(variable, fallback):
    configured = Path(os.environ.get(variable, ""))
    return configured if configured.is_absolute() else Path.home() / fallback


def set_autostart(enabled, launcher):
    """Write only our own per-user desktop entry, without a shell command."""
    folder = xdg_path("XDG_CONFIG_HOME", ".config") / "autostart"
    entry = folder / "downaudible.desktop"
    if not enabled:
        entry.unlink(missing_ok=True)
        return
    path = str(launcher.resolve(strict=True))
    if any(char in path for char in "\n\r\t"):
        raise ValueError(tr("Choose an application path without line breaks or tabs for startup at login."))
    # Escape Exec argument syntax, then the desktop file's string syntax.
    escaped = "".join("\\" + c if c in '\\"`$' else c for c in path)
    escaped = escaped.replace("\\", "\\\\").replace("%", "%%")
    folder.mkdir(mode=0o700, parents=True, exist_ok=True)
    stream = tempfile.NamedTemporaryFile(dir=folder, mode="w", encoding="utf-8", delete=False)
    tmp = Path(stream.name)
    try:
        with stream:
            stream.write('[Desktop Entry]\nType=Application\nName=DownAudible\n'
                         f'Exec="{escaped}" --login\nTerminal=false\n')
        tmp.replace(entry)
    finally:
        tmp.unlink(missing_ok=True)


class SecretStore:
    """Store secrets in the desktop Secret Service. Lookup attributes are public."""

    def __init__(self, directory):
        self.profile = sha256(os.fsencode(directory.resolve())).hexdigest()

    def _access(self, account, operation):
        try:
            import gi
            gi.require_version("Secret", "1")
            from gi.repository import GLib, Secret
        except (ImportError, ValueError):
            raise OSError(tr("Install the Secret Service bindings.")) from None
        schema = Secret.Schema.new("com.tbmw.downaudible.Session", Secret.SchemaFlags.NONE,
                                   {"profile": Secret.SchemaAttributeType.STRING,
                                    "account": Secret.SchemaAttributeType.STRING})
        try:
            return operation(Secret, schema, {"profile": self.profile, "account": account})
        except GLib.Error:
            raise OSError(tr("Could not access the desktop keyring.")) from None

    def read(self, account):
        return self._access(account, lambda api, schema, attrs: api.password_lookup_sync(schema, attrs, None))

    def write(self, account, value):
        if value is None:
            self._access(account, lambda api, schema, attrs: api.password_clear_sync(schema, attrs, None))
            if self.read(account) is not None:
                raise OSError(tr("Could not remove the saved secret."))
        elif not self._access(account, lambda api, schema, attrs: api.password_store_sync(
                schema, attrs, api.COLLECTION_DEFAULT, "DownAudible", value, None)):
            raise OSError(tr("Could not save the secret."))
