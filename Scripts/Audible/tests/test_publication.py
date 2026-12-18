"""Exercise publication checks with the real library and download item models."""

import unittest
from pathlib import Path
from unittest.mock import AsyncMock, patch

import httpx
from audible_cli.models import LibraryItem
from audible_helper import (
    check_license_response,
    download_book,
    failure_code,
    library_item,
    list_books,
)
from audible_reports import audio_offers
from download_transfer import DownloadedFile, OperationError

ASIN = "B000000001"
OFFLINE = {"is_consumable_offline": True}
CODECS = [{"name": "aax_44100_128", "enhanced_codec": "LC_128_44100_stereo"}]


class PublicationTests(unittest.IsolatedAsyncioTestCase):
    def setUp(self):
        self.book = {
            "asin": ASIN,
            "title": "Preorder",
            "release_date": "2020-01-01",
            "publication_datetime": "2999-01-01T00:00:00Z",
            "available_codecs": CODECS,
        }
        self.client = AsyncMock()
        self.client.get.side_effect = self.get
        self.part = {
            "asin": "B000000002",
            "content_delivery_type": "AudioPart",
            "customer_rights": OFFLINE,
            "available_codecs": CODECS,
        }
        self.client.session.head.return_value = httpx.Response(
            302, headers={"location": "https://media.invalid/book.aax"}
        )

    def get(self, path, **params):
        if path == f"library/{ASIN}":
            self.assertIn("is_playable", params["response_groups"].replace(" ", "").split(","))
            return {"item": self.book.copy()}
        self.assertEqual(path, "library")
        item = self.book
        if "parent_asin" in params:
            self.assertEqual(params["parent_asin"], ASIN)
            item = self.part
        return httpx.Response(200, json={"items": [item]}, headers={"total-count": "1"})

    async def offers(self):
        item = await library_item(self.client, ASIN)
        grant = {"content_metadata": {"content_reference": {"codec": "mp4a.40.2"}}}
        with (
            patch.object(LibraryItem, "get_license", return_value={"content_license": grant}),
            patch("widevine_download.WidevineLicenseClient") as widevine,
        ):
            widevine.return_value.license = AsyncMock(return_value=grant)
            report = await audio_offers(
                item, None, "best", True, 5, check_license_response, failure_code
            )
        return report["offers"]

    async def download(self, mode="aaxOnly"):
        options = {"format": mode, "preferWholeBookDownloads": False}
        target = DownloadedFile(Path("book.aaxc" if mode == "aaxcOnly" else "book.aax"))
        with patch("audible_helper.stream_file", return_value=target) as stream:
            result = await download_book(self.client, None, ASIN, Path(), options)
        stream.assert_awaited_once()
        return [part["asin"] for part in result["parts"]]

    async def test_playable_offline_book_with_future_timestamp(self):
        original = self.book
        for signals in (
            {"is_playable": True, "customer_rights": OFFLINE},
            {"customer_rights": OFFLINE | {"is_consumable": True}},
        ):
            with self.subTest(signals=signals):
                self.book = original | signals
                (book,) = await list_books(self.client, {})
                self.assertTrue(book["isDownloadable"])
                self.assertIsNone(book["downloadUnavailableReason"])
                self.assertEqual(
                    {offer["format"]: offer["status"] for offer in await self.offers()},
                    {"aax": "available", "aaxc": "available", "widevine": "available"},
                )
                self.assertEqual(await self.download(), [ASIN])

    async def test_aaxc_url_accepts_playable_book_with_future_timestamp(self):
        self.book.update(is_playable=True, customer_rights=OFFLINE)
        metadata = {
            "content_url": {"offline_url": "https://media.invalid/book.aaxc"},
            "content_reference": {"content_format": "LC_128_44100_stereo"},
        }
        grant = {"content_license": {"content_metadata": metadata}}
        with patch.object(LibraryItem, "get_license", return_value=grant) as license_request:
            self.assertEqual(await self.download("aaxcOnly"), [ASIN])
        license_request.assert_awaited_once()

    async def test_future_timestamp_does_not_override_a_license_refusal(self):
        self.book.update(is_playable=True, customer_rights=OFFLINE)
        with (
            patch.object(LibraryItem, "get_license", side_effect=OperationError("licenseDenied")),
            self.assertRaisesRegex(OperationError, "^licenseDenied$"),
        ):
            await self.download("aaxcOnly")

    async def test_future_timestamp_requires_both_account_signals(self):
        original = self.book
        for signals in (
            {},
            {"is_listenable": True, "customer_rights": OFFLINE},
            {"is_playable": False, "customer_rights": OFFLINE},
            {"is_playable": False, "customer_rights": OFFLINE | {"is_consumable": True}},
            {"is_playable": True, "customer_rights": OFFLINE | {"is_consumable": False}},
            {"is_playable": True},
            {"is_playable": "true", "customer_rights": OFFLINE},
            {"is_playable": True, "customer_rights": {"is_consumable_offline": "true"}},
            {"is_playable": True, "customer_rights": {"is_consumable_offline": False}},
        ):
            with self.subTest(signals=signals):
                self.book = original | signals
                (book,) = await list_books(self.client, {})
                self.assertFalse(book["isDownloadable"])
                self.assertEqual(book["downloadUnavailableReason"], "unpublished")
                self.assertEqual({offer["reason"] for offer in await self.offers()}, {"notPublished"})
                with self.assertRaisesRegex(OperationError, "^notPublished$"):
                    await self.download()
                self.client.session.head.assert_not_awaited()
                self.client.post.assert_not_awaited()

    async def test_audio_part_inherits_publication_from_parent(self):
        self.book.update(
            content_delivery_type="MultiPartBook", has_children=True,
            is_playable=False, customer_rights=OFFLINE,
        )
        with self.assertRaisesRegex(OperationError, "^notPublished$"):
            await self.download()
        self.client.session.head.assert_not_awaited()

        self.book["is_playable"] = True
        self.part["is_playable"] = False
        with self.assertRaisesRegex(OperationError, "^notPublished$"):
            await self.download()
        self.client.session.head.assert_not_awaited()

        del self.part["is_playable"]
        self.assertEqual(await self.download(), [self.part["asin"]])

    async def test_direct_audio_part_without_parent_uses_own_publication(self):
        self.book.update(
            content_delivery_type="AudioPart", customer_rights=OFFLINE,
            publication_datetime="2020-01-01T00:00:00Z",
        )
        self.assertEqual(await self.download(), [ASIN])
