"""Exercise language negotiation without requiring a desktop session."""

import os
from pathlib import Path
from tempfile import TemporaryDirectory
from unittest import TestCase
from unittest.mock import patch

from downaudible_windows import localization as language


class LanguageTests(TestCase):
    def setUp(self):
        self.enterContext(patch.object(language, "current"))
        self.enterContext(patch.object(language, "_messages"))

    def test_order_regions_and_fallback(self):
        self.assertEqual(language.match(["ja", "fr-CA", "de"]), "fr")
        self.assertEqual(language.match(["en_GB.UTF-8", "es"]), "en-GB")
        self.assertEqual(language.match(["es-MX"]), "es")
        self.assertEqual(language.match(["ja"]), "en-US")
        with patch.object(language.sys, "platform", "linux"), \
                patch.dict(os.environ, {"LANGUAGE": "nl:it_IT", "LANG": "de_DE.UTF-8"}, clear=True):
            language.configure("system")
            self.assertEqual(language.current, "it")
            language.configure("en-GB")
            self.assertEqual(language.current, "en-GB")

    def test_every_bundled_language(self):
        for code, name in zip(language.LANGUAGES, ("Library", "Library", "Bibliothèque", "Biblioteca",
                                                   "Bibliothek", "Libreria"), strict=True):
            with self.subTest(code=code):
                language.configure(code)
                self.assertEqual(language.tr("Library"), name)
                self.assertEqual(language.tr("Unknown key {0}", "50% {1}"), "Unknown key 50% {1}")
        language.configure("en-US")
        self.assertEqual(language.tr("Cancelled"), "Canceled")
        language.configure("en-GB")
        self.assertEqual(language.tr("Cancelled"), "Cancelled")

    def test_preference_corruption_and_missing_resources(self):
        with TemporaryDirectory() as folder:
            home = Path(folder)
            self.assertEqual(language.preference(home), "system")
            for content in ('"ja"', '[]', 'invalid'):
                (home / "Language.json").write_text(content, encoding="utf-8")
                self.assertEqual(language.preference(home), "system")
            with patch.object(language, "LOCALES", home):
                language.configure("fr")
                self.assertEqual(language.tr("Library"), "Library")
                (home / "fr.json").write_text('{"{0} {1}": "{1} {0}"}', encoding="utf-8")
                language.configure("fr")
                self.assertEqual(language.tr("{0} {1}", "100%", "{0}"), "{0} 100%")
