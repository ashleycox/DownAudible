"""Native desktop checks using a temporary profile and synthetic secrets."""

import os
from pathlib import Path
import sys
from tempfile import TemporaryDirectory
from unittest import TestCase, skipUnless
from unittest.mock import patch

from downaudible_windows.audible import AudibleClient, AudibleError
from downaudible_windows.desktop import set_autostart
from downaudible_windows.state import app_data, native_folder_template


@skipUnless(sys.platform == "linux", "Linux desktop integration")
class DesktopTests(TestCase):
    def setUp(self):
        self.root = Path(self.enterContext(TemporaryDirectory()))
        self.enterContext(patch.dict(os.environ, {"XDG_DATA_HOME": str(self.root), "XDG_CONFIG_HOME": str(self.root)}))
        self.client = AudibleClient(self.root, self.root)

    def test_single_instance_lock_follows_socket_lifetime(self):
        from downaudible_windows.background import LinuxOpenWindowSignal
        first = LinuxOpenWindowSignal(self.root.name)
        second = LinuxOpenWindowSignal(self.root.name)
        self.addCleanup(first.close)
        self.addCleanup(second.close)
        self.assertTrue(first.claim())
        self.assertFalse(second.claim())
        self.assertTrue(second.request())
        self.assertEqual(first.sock.recv(16), b"open")
        first.close()
        self.assertTrue(second.claim())

    def test_profile_and_login(self):
        self.assertEqual(app_data(), self.root / "downaudible")
        self.assertEqual(native_folder_template(r"{author}\{title}"), "{author}/{title}")
        launcher = self.root / 'An app 50% "quoted"'
        launcher.touch()
        set_autostart(True, launcher)
        entry = self.root / "autostart/downaudible.desktop"
        self.assertIn('Exec="', entry.read_text())
        self.assertIn('50%%', entry.read_text())
        self.assertIn('" --login', entry.read_text())
        set_autostart(False, launcher)
        self.assertFalse(entry.exists())

    def test_missing_vault_does_not_save_secrets_to_disk(self):
        with patch.object(self.client._secrets, "write", side_effect=OSError):
            with self.assertRaises(AudibleError) as raised:
                self.client.save_session("demo", "synthetic")
        self.assertEqual(raised.exception.code, "vault")
        self.assertFalse(list(self.root.iterdir()))

    def test_changed_file_and_symlink_are_never_trashed(self):
        from downaudible_windows.media_recycle import recycle_source
        path = self.root / "Synthetic.m4b"
        path.write_bytes(b"audio")
        revision = path.stat()
        path.write_bytes(b"new audio")
        self.assertFalse(recycle_source(path, revision))
        link = path.with_suffix(".link")
        link.symlink_to(path)
        self.assertFalse(recycle_source(link, path.stat()))
        self.assertTrue(path.exists())

    @skipUnless(os.environ.get("DOWNAUDIBLE_TEST_KEYRING") == "1", "Requires an isolated, unlocked test keyring")
    def test_secret_service_round_trip_and_rollback(self):
        client = self.client
        self.addCleanup(client.remove_session, "demo")
        client.save_session("demo", "synthetic")
        self.assertEqual(client.session("demo"), "synthetic")
        self.assertFalse(AudibleClient(self.root, self.root / "other").has_session("demo"))
        with self.assertRaises(ValueError):
            with client.session_change("demo", "replacement"):
                self.assertEqual(client.session("demo"), "replacement")
                raise ValueError("test rollback")
        self.assertEqual(client.session("demo"), "synthetic")
        client.remove_session("demo")
        self.assertFalse(client.has_session("demo"))
        self.assertFalse((self.root / "Accounts").exists())
