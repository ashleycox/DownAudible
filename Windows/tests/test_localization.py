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
        self.assertEqual(language.match(["fi", "fr-CA", "de"]), "fr")
        self.assertEqual(language.match(["en_GB.UTF-8", "es"]), "en-GB")
        self.assertEqual(language.match(["es-MX"]), "es")
        self.assertEqual(language.match(["fi"]), "en-US")
        for locale, expected in (
            ("pt_BR.UTF-8", "pt-BR"), ("pt-PT", "pt-PT"), ("pt", "pt-BR"), ("pt-AO", "pt-PT"),
            ("ja-JP", "ja"), ("nl_BE", "nl"), ("pl_PL", "pl"), ("sv-FI", "sv"),
            ("da-DK", "da"), ("nb_NO", "nb"), ("no-NO", "nb"),
        ):
            with self.subTest(locale=locale):
                self.assertEqual(language.match([locale, "en-US"]), expected)
        with patch.object(language.sys, "platform", "linux"), \
                patch.dict(os.environ, {"LANGUAGE": "nl:it_IT", "LANG": "de_DE.UTF-8"}, clear=True):
            language.configure("system")
            self.assertEqual(language.current, "nl")
            language.configure("en-GB")
            self.assertEqual(language.current, "en-GB")
            language.configure("system")
            self.assertEqual(language.current, "nl")

    def test_every_bundled_language(self):
        libraries = {
            "en-US": "Library", "en-GB": "Library", "fr": "Bibliothèque", "es": "Biblioteca",
            "de": "Bibliothek", "it": "Libreria", "pt-BR": "Biblioteca", "pt-PT": "Biblioteca",
            "ja": "ライブラリ", "nl": "Bibliotheek", "pl": "Biblioteka", "sv": "Bibliotek",
            "da": "Bibliotek", "nb": "Bibliotek",
        }
        self.assertEqual(libraries.keys(), language.LANGUAGES.keys())
        for code, name in libraries.items():
            with self.subTest(code=code):
                self.assertEqual(language.match([code]), code)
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
            for content in ('"fi"', '[]', 'invalid'):
                (home / "Language.json").write_text(content, encoding="utf-8")
                self.assertEqual(language.preference(home), "system")
            with patch.object(language, "LOCALES", home):
                language.configure("fr")
                self.assertEqual(language.tr("Library"), "Library")
                (home / "fr.json").write_text('{"{0} {1}": "{1} {0}"}', encoding="utf-8")
                language.configure("fr")
                self.assertEqual(language.tr("{0} {1}", "100%", "{0}"), "{0} 100%")
