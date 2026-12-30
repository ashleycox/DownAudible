"""Tests for source reuse and fallback without service accounts."""

from copy import deepcopy
from pathlib import Path
from tempfile import TemporaryDirectory
from threading import Event, Thread
from unittest import TestCase
from unittest.mock import Mock

from downaudible_windows.audible import AudibleError
from downaudible_windows.book_files import inventory
from downaudible_windows.jobs import JobRunner
from downaudible_windows.media import OutputSpec
from downaudible_windows.pacing import DownloadDeferred
from downaudible_windows.queue import BatchQueue
from downaudible_windows.state import DEFAULTS


class LibraryJobTests(TestCase):
    def setUp(self):
        self.directory = TemporaryDirectory()
        self.addCleanup(self.directory.cleanup)
        self.root = Path(self.directory.name).resolve()
        self.settings = deepcopy(DEFAULTS)
        self.settings["archive_root"] = str(self.root / "Audiobooks")
        self.settings["conversion"].update(embed_chapters=False, embed_artwork=False)
        self.client = Mock()
        self.tools = Mock()
        self.tools.convert.side_effect = self.convert
        self.runner = JobRunner(self.root / "App", self.client, self.tools)
        self.sources = []
        self.book = {"asin": "DEMO000001", "title": "Sample Book", "authors": ["Example Author"], "isDownloadable": True}
        self.job = {"id": "sample-job", "kind": "Download", "title": "Sample Book", "book": self.book,
                    "options": {"downloadAudio": True, "convert": True, "keepOriginal": True},
                    "account_id": "example"}

    def convert(self, inputs, directory, options, *, destinations, **fields):
        self.sources = [item.path for item in inputs]
        output, = destinations([OutputSpec("m4b")])
        output.parent.mkdir(parents=True, exist_ok=True)
        output.write_bytes(b"synthetic output")
        return [output]

    def run_job(self):
        return self.runner.run(self.job, self.settings, Event(), Mock())

    def test_local_output_options_are_independent_and_preserve_existing_files(self):
        source = self.root / "My Book.Part.1.m4b"
        source.write_bytes(b"original")
        self.tools.scan.return_value = []
        self.settings.update(folder_template="{format}", filename_template="{title}", filename_case="uppercase")
        for beside in (False, True):
            for keep in (False, True):
                with self.subTest(beside=beside, keep=keep):
                    self.settings.update(save_beside_source=beside, keep_source_filename=keep)
                    self.job = {"kind": "Conversion", "title": "Book", "id": f"local-{beside}-{keep}", "grouped": True,
                                "source": str(source), "metadata": {"title": "Different"}}
                    files, warnings = self.run_job()
                    self.assertEqual(warnings, [])
                    parent = self.root if beside else self.root / "Audiobooks" / "M4B"
                    name = "My Book.Part.1 (2).m4b" if beside else source.name
                    self.assertEqual(files, [parent / (name if keep else "DIFFERENT.m4b")])
                    self.assertEqual(self.run_job()[0], files)
                    self.assertEqual(source.read_bytes(), b"original")

    def test_source_named_chapters_keep_their_numbers_and_are_linked_outside_the_archive(self):
        source = self.root / "First Edition.m4a"
        source.write_bytes(b"original")
        self.tools.scan.return_value = []
        self.settings.update(save_beside_source=True, keep_source_filename=True)
        association = {"account_id": "example", "asin": self.book["asin"], "complete": True}
        self.job = {"id": "local", "source": str(source), "title": "Book", "kind": "Conversion",
                    "book_file": association}
        existing = self.root / "First Edition - 01.mp3"
        existing.write_bytes(b"existing")

        def chapters(inputs, directory, options, *, destinations, **kwargs):
            outputs = destinations([OutputSpec("mp3", chapter_number=i) for i in (1, 2)])
            for file in outputs:
                file.write_bytes(b"chapter")
            return outputs

        self.tools.convert.side_effect = chapters
        files, warnings = self.run_job()
        self.assertEqual(warnings, [])
        self.assertEqual(files, [self.root / "First Edition - 01 (2).mp3", self.root / "First Edition - 02.mp3"])
        self.assertEqual(existing.read_bytes(), b"existing")
        self.assertEqual(self.run_job()[0], files)
        self.tools.convert.assert_called_once()
        group, = inventory(self.runner.data_dir, {}, "example", self.book["asin"])
        self.assertFalse(group.managed)

    def test_existing_matched_audio_converts_without_downloading_again(self):
        audio = self.root / "Matched Audio.m4a"
        audio.write_bytes(b"synthetic original")
        self.settings.update(save_beside_source=True, keep_source_filename=True)
        self.job["matched_sources"] = [str(audio)]
        result, warnings = self.run_job()
        self.assertEqual(self.sources, [audio])
        self.assertEqual(warnings, [])
        output, = [file for file in result if file.suffix == ".m4b"]
        self.assertTrue(output.is_relative_to(self.root / "Audiobooks"))
        self.assertNotEqual(output.stem, audio.stem)
        self.assertEqual(set(path.suffix for path in result), {".m4a", ".m4b"})
        self.assertEqual(audio.read_bytes(), b"synthetic original")
        self.client.run.assert_not_called()

    def test_redirected_new_copy_uses_a_separate_receipt_with_the_same_source(self):
        audio = self.root / "Matched Audio.m4a"
        audio.write_bytes(b"synthetic original")
        self.job["matched_sources"] = [str(audio)]
        self.settings["existing_files"] = "new"
        original, _ = self.run_job()
        target = self.root / "New destination"
        self.job["receipt_id"] = "redirected"
        self.job["options"]["destination"] = str(target)
        redirected, _ = self.run_job()
        self.assertTrue(redirected)
        self.assertTrue(all(path.is_relative_to(target) for path in redirected))
        self.assertTrue(all(path.exists() for path in original))
        self.assertTrue(set(original).isdisjoint(redirected))
        self.client.run.assert_not_called()
        self.assertEqual(self.run_job()[0], redirected)

    def test_multiple_outputs_retry_only_unfinished_group_and_send_selected_copy(self):
        audio = self.root / "Source.m4a"
        audio.write_bytes(b"original")
        self.job["matched_sources"] = [str(audio)]
        profile = self.settings["conversion"]
        profile.update(additional=[dict(profile, format="mp3", chapter_mode="separate", output_id="chapters")],
                       upload_id="chapters")
        attempted, sent = [], []
        self.runner.completed_download = lambda book, receipt: sent.append(receipt.groups["conversion"])

        def convert(inputs, directory, options, *, destinations, **fields):
            attempted.append(options["format"])
            if len(attempted) == 2:
                raise InterruptedError
            specs = [OutputSpec("mp3", chapter_number=i, chapter_title=f"Part {i}") for i in (1, 2)]
            files = destinations(specs if options["format"] == "mp3" else [OutputSpec("m4b")])
            for file in files:
                file.parent.mkdir(parents=True, exist_ok=True)
                file.write_bytes(b"synthetic")
            return files

        self.tools.convert.side_effect = convert
        with self.assertRaises(InterruptedError):
            self.run_job()
        self.assertFalse(sent)
        files, warnings = self.run_job()
        self.assertEqual(warnings, [])
        self.assertEqual(attempted, ["m4b", "mp3", "mp3"])
        self.assertEqual(sent, [[str(path) for path in files if path.suffix == ".mp3"]])
        self.assertEqual(len(sent[0]), 2)
        self.assertTrue(all(call.args[0] == "chapters" for call in self.client.run.call_args_list))

    def test_library_bound_conversions_keep_original_and_track_outputs_individually(self):
        audio = self.root / "Source.m4a"
        audio.write_bytes(b"synthetic original")
        association = {"account_id": "example", "asin": self.book["asin"], "complete": True}

        def convert(inputs, directory, options, *, destinations, **fields):
            self.assertEqual([item.path for item in inputs], [audio])
            self.assertFalse(options["move_aax_to_trash"])
            mode = options["chapter_mode"]
            specs = [OutputSpec(options["format"], chapter_number=part, chapter_title=f"Part {part}")
                     for part in (1, 2)] if mode == "separate" else [OutputSpec(options["format"])]
            outputs = destinations(specs)
            for path in outputs:
                path.parent.mkdir(parents=True, exist_ok=True)
                path.write_bytes(b"synthetic audio")
            return outputs

        self.tools.convert.side_effect = convert
        settings = deepcopy(self.settings)
        jobs = [
            {**self.job, "kind": kind, "id": identifier, "book_file": association, "source": str(audio),
             "options": {"format": output_format, "chapter_mode": mode, "move_aax_to_trash": True}}
            for kind, identifier, output_format, mode in (
                ("Conversion", "m4b", "m4b", "single"),
                ("Conversion", "mp3", "mp3", "separate"),
                ("Edit", "edit", "m4b", "single"),
            )
        ]
        for root, job in zip(("One", "Two", "One"), jobs, strict=True):
            settings["archive_root"] = str(self.root / root)
            self.assertEqual(self.runner.run(job, settings, Event(), Mock())[1], [])
        copies = inventory(self.runner.data_dir, {}, "example", self.book["asin"])
        self.assertEqual([(copy.kind, copy.format, len(copy.files)) for copy in copies],
                         [("conversion", "M4B", 1), ("conversion", "MP3", 2), ("edited", "M4B", 1)])
        self.assertFalse(copies[-1].counts_as_backup)
        self.assertEqual(audio.read_bytes(), b"synthetic original")
        self.runner.run(jobs[-1], settings, Event(), Mock())
        self.assertEqual(self.tools.convert.call_count, 3)

    def test_widevine_uses_only_the_opted_in_accounts_automatic_format(self):
        self.runner.widevine_enabled = lambda account: account == "example"
        self.client.widevine_cdm.return_value = "Zml4dHVyZQ=="
        self.tools.ffmpeg = self.root / "ffmpeg.exe"
        for account, mode in (("another-account", "preferAAX"), ("example", "aaxOnly"), ("example", "aaxcOnly")):
            self.assertEqual(self.runner.widevine_download_fields(account, {"format": mode}), {})
        self.client.widevine_cdm.assert_not_called()

        def download(command, **fields):
            self.assertEqual(command, "download")
            self.assertEqual(fields["account_id"], "example")
            self.assertEqual(fields["widevineCDM"], "Zml4dHVyZQ==")
            self.assertEqual(fields["ffmpeg"], str(self.tools.ffmpeg))
            self.assertNotIn("widevineCDM", fields["options"])
            source = Path(fields["directory"]) / "Source.m4a"
            source.write_bytes(b"synthetic source")
            return {"parts": [{"file": source.name}]}

        self.client.run.side_effect = download
        outputs, warnings = self.run_job()
        self.client.widevine_cdm.assert_called_once_with("example")
        self.assertEqual(warnings, [])
        self.assertEqual({path.suffix for path in outputs}, {".m4a", ".m4b"})

    def test_pacing_counts_transferred_audio_bytes_and_leaves_local_conversion_available(self):
        def audible(command, **fields):
            self.assertEqual(command, "download")
            path = Path(fields["directory"]) / "Source.m4a"
            path.write_bytes(b"bigger than the transferred portion")
            return {"parts": [{"file": path.name, "downloadedBytes": 5}]}

        self.runner.pacer.configure({"scope": "all", "unit": "books", "quantity": 1})
        self.client.run.side_effect = audible
        self.run_job()
        self.assertEqual([entry.bytes for entry in self.runner.pacer.usage], [5])
        self.job["id"] = "second-job"
        self.book.update(asin="DEMO000002", title="Second Book")
        with self.assertRaises(DownloadDeferred):
            self.run_job()
        self.client.run.assert_called_once()
        matched = self.root / "Matched.m4a"
        matched.write_bytes(b"synthetic local audio")
        self.job["matched_sources"] = [str(matched)]
        _, warnings = self.run_job()
        self.assertEqual(warnings, [])
        self.assertEqual(self.sources, [matched])
        self.client.run.assert_called_once()
        self.assertEqual(len(self.runner.pacer.usage), 1)

    def test_audible_activation_error_uses_fallback_and_keeps_saved_aax(self):
        def audible(command, *, options, **fields):
            if command == "activation":
                raise AudibleError("activation")
            self.assertEqual(command, "download")
            suffix = ".aaxc" if options["format"] == "aaxcOnly" else ".aax"
            file = Path(fields["directory"]) / ("Sample" + suffix)
            file.write_bytes(b"synthetic source")
            credentials = {"contentKey": "0" * 32, "contentIV": "1" * 32} if suffix == ".aaxc" else {}
            return {"parts": [{"file": file.name, "credentials": credentials}]}

        self.client.run.side_effect = audible
        result, warnings = self.run_job()
        self.assertEqual(warnings, [])
        self.assertEqual(self.sources[0].suffix, ".aaxc")
        self.assertEqual(set(path.suffix for path in result), {".aax", ".m4b"})
        self.assertTrue(all(path.exists() for path in result))

    def test_aaxc_fallback_waits_for_the_same_batch_download_slot(self):
        self.settings.update(download_limit=1, conversion_limit=1)
        other = deepcopy(self.job)
        other["title"] = other["book"]["title"] = "Other Book"
        other["book"]["asin"] = "DEMO000002"
        second_downloading, release_second = Event(), Event()
        waiting, fallback_downloading, release_fallback = Event(), Event(), Event()
        second_converting, finished = Event(), Event()

        def audible(command, *, options, **fields):
            if command == "activation":
                self.assertTrue(second_downloading.wait(5))
                raise AudibleError("activation")
            self.assertEqual(command, "download")
            credentials = {}
            if fields["asin"] == other["book"]["asin"]:
                suffix = ".m4a"
                second_downloading.set()
                self.assertTrue(release_second.wait(5))
            elif options["format"] == "aaxcOnly":
                suffix = ".aaxc"
                credentials = {"contentKey": "0" * 32, "contentIV": "1" * 32}
                fallback_downloading.set()
                self.assertTrue(release_fallback.wait(5))
            else:
                suffix = ".aax"
            path = Path(fields["directory"]) / ("Sample" + suffix)
            path.write_bytes(b"synthetic source")
            return {"parts": [{"file": path.name, "credentials": credentials}]}

        def convert(inputs, *args, **fields):
            if fields["metadata"]["asin"] == other["book"]["asin"]:
                second_converting.set()
            return self.convert(inputs, *args, **fields)

        def changed():
            jobs = queue.snapshot()["current"]["jobs"]
            if jobs[0]["detail"] == "Waiting for an available download slot":
                waiting.set()

        self.client.run.side_effect = audible
        self.tools.convert.side_effect = convert
        queue = BatchQueue(self.root / "Queue.json", self.runner.run, changed, lambda *args: finished.set())
        self.addCleanup(queue.workers.shutdown)
        self.addCleanup(release_second.set)
        self.addCleanup(release_fallback.set)
        queue.submit([self.job, other], self.settings)
        self.assertTrue(second_downloading.wait(5))
        self.assertTrue(waiting.wait(5))
        self.assertFalse(fallback_downloading.is_set())
        release_second.set()
        self.assertTrue(fallback_downloading.wait(5))
        self.assertTrue(second_converting.wait(5))
        release_fallback.set()
        self.assertTrue(finished.wait(5))
        self.assertEqual([job["status"] for job in queue.snapshot()["current"]["jobs"]], ["Completed", "Completed"])

    def test_waiting_for_a_download_slot_is_cancellable(self):
        self.settings["download_limit"] = 1
        stop, waiting, interrupted = Event(), Event(), Event()

        def run():
            try:
                with self.runner.transfer_slot("download", self.settings, stop, lambda detail: waiting.set()):
                    pass
            except InterruptedError:
                interrupted.set()

        with self.runner.transfer_slot("download", self.settings, Event(), Mock()):
            waiter = Thread(target=run)
            waiter.start()
            self.addCleanup(waiter.join, 5)
            self.assertTrue(waiting.wait(5))
            stop.set()
            self.assertTrue(interrupted.wait(5))


    def test_missing_companion_retries_only_its_group_and_keeps_the_archive_layout(self):
        self.book["hasPDF"] = False

        def audible(command, **fields):
            folder = Path(fields["directory"])
            if command == "download":
                path = folder / "Source.m4a"
                path.write_bytes(b"synthetic original")
                return {"parts": [{"file": path.name}]}
            self.assertEqual(command, "jsonExtras")
            path = folder / "chapters.json"
            path.write_text("{}", encoding="utf-8")
            return {"chapters": path.name}

        self.client.run.side_effect = audible
        audio_only, warnings = self.run_job()
        self.assertFalse(warnings)
        self.client.run.reset_mock()
        self.job["options"].update(downloadChapters=True, downloadPDF=True)
        first, warnings = self.run_job()
        self.assertFalse(warnings)
        self.client.run.assert_called_once()
        self.assertEqual(first[:2], audio_only)
        original, converted, chapters = first
        self.assertEqual(original.parent, chapters.parent)
        self.assertEqual(chapters.name, "Sample Book - Chapters.json")
        self.assertEqual(converted.suffix, ".m4b")
        chapters.unlink()
        self.client.run.reset_mock()
        self.tools.convert.reset_mock()
        second, warnings = self.run_job()
        self.assertFalse(warnings)
        self.assertEqual(first, second)
        self.client.run.assert_called_once()
        self.assertEqual(self.client.run.call_args.args, ("jsonExtras",))
        self.tools.convert.assert_not_called()

    def test_restart_download_ignores_matches_and_existing_receipts(self):
        local = self.root / "Matched.m4a"
        local.write_bytes(b"synthetic local source")
        self.job["matched_sources"] = [str(local)]
        old, _ = self.run_job()

        def audible(command, **fields):
            self.assertEqual(command, "download")
            path = Path(fields["directory"]) / "New.m4a"
            path.write_bytes(b"new source")
            return {"parts": [{"file": path.name}]}

        self.client.run.side_effect = audible
        self.job.update(restart=True, replacement_id="replacement")
        new, _ = self.run_job()
        self.assertEqual(len(new), 2)
        self.assertTrue(set(old).isdisjoint(new))
        self.assertEqual(new[0].read_bytes(), b"new source")
        self.job["restart"] = False
        self.client.run.reset_mock()
        retried, _ = self.run_job()
        self.assertEqual(new, retried)
        self.client.run.assert_not_called()

    def test_partial_download_paths_are_scoped_to_destination(self):
        standard = self.runner.stage_for(self.job, self.settings)
        self.job["options"]["destination"] = str(self.root / "Another archive")
        different = self.runner.stage_for(self.job, self.settings)
        self.assertNotEqual(standard.path, different.path)
        standard.path.mkdir(parents=True)
        self.assertFalse(self.runner.has_partial(self.job, self.settings))

    def test_player_retries_are_independent_of_companion_warnings_and_audio_mode(self):
        def audible(command, **fields):
            if command == "extras":
                return {}
            self.assertEqual(command, "download")
            path = Path(fields["directory"]) / "Source.m4a"
            path.write_bytes(b"synthetic source")
            return {"parts": [{"file": path.name}]}

        self.client.run.side_effect = audible
        player = self.runner._open_in_player = Mock()
        self.job["options"].update(open_after_saving="original", downloadPDF=True)
        files, warnings = self.run_job()
        original, converted = files
        player.assert_called_once_with(original)
        self.assertIn("Companion PDF unavailable.", warnings)

        self.run_job()
        player.assert_called_once_with(original)
        player.reset_mock()
        self.job["options"]["open_after_saving"] = "converted"
        player.side_effect = OSError("No default player")
        retried, warnings = self.run_job()
        self.assertEqual(retried, files)
        player.assert_called_once_with(converted)
        self.assertTrue(any("could not open" in warning for warning in warnings))

        player.side_effect = None
        player.reset_mock()
        self.run_job()
        player.assert_called_once_with(converted)
        self.run_job()
        player.assert_called_once_with(converted)

    def test_failed_pdf_save_preserves_audio_and_still_saves_chapters(self):
        def audible(command, **fields):
            folder = Path(fields["directory"])
            key, name = {"download": ("audio", "Source.m4a"), "extras": ("pdf", "book.pdf"),
                         "jsonExtras": ("chapters", "chapters.json")}[command]
            (folder / name).write_bytes(b"synthetic fixture")
            return {"parts": [{"file": name}]} if key == "audio" else {key: name}

        self.client.run.side_effect = audible
        save_file = self.runner._save_download_file

        def save(layout, book, files, stop, source, **naming):
            if source.suffix == ".pdf":
                raise OSError("Archive file unavailable")
            return save_file(layout, book, files, stop, source, **naming)

        self.runner._save_download_file = save
        self.job["options"].update(downloadPDF=True, downloadChapters=True)

        files, warnings = self.run_job()
        self.assertEqual({path.suffix for path in files}, {".m4a", ".m4b", ".json"})
        self.assertTrue(any("Could not save companion pdf" in warning for warning in warnings))

    def test_cleanup_preference_does_not_duplicate_identical_output(self):
        def audible(command, **fields):
            self.assertEqual(command, "download")
            path = Path(fields["directory"]) / "Source.m4a"
            path.write_bytes(b"synthetic source")
            return {"parts": [{"file": path.name}]}

        self.client.run.side_effect = audible
        files, _ = self.run_job()
        self.client.run.reset_mock()
        self.tools.convert.reset_mock()
        self.settings["conversion"].update(move_aax_to_trash=True, mp3_bitrate_mode="variable", mp3_quality=8)

        reused, warnings = self.run_job()

        self.assertEqual(reused, files)
        self.assertFalse(warnings)
        self.client.run.assert_not_called()
        self.tools.convert.assert_not_called()

    def test_partial_detection_requires_nonempty_audio_and_includes_fallback(self):
        stage = self.runner.stage_for(self.job, self.settings)
        folder = stage.prepare()
        (folder / "Companion.pdf.partial").write_bytes(b"some bytes")
        (folder / "Empty.aax.partial").touch()
        self.assertFalse(self.runner.has_partial(self.job, self.settings))
        fallback = folder / "Conversion Source"
        fallback.mkdir()
        (fallback / "Sample.aaxc.partial").write_bytes(b"some audio")
        self.assertTrue(self.runner.has_partial(self.job, self.settings))
        self.job["options"]["downloadAudio"] = False
        self.assertFalse(self.runner.has_partial(self.job, self.settings))


    def test_retry_requests_only_missing_cover_sizes_and_keeps_completed_artwork(self):
        self.settings["api"]["coverSizes"] = [500, 252]
        self.job["options"].update(downloadAudio=False, downloadCover=True)

        def audible(command, **fields):
            self.assertEqual(command, "extras")
            sizes = fields["options"]["coverSizes"]
            size = 500 if len(sizes) == 2 else sizes[0]
            cover = Path(fields["directory"]) / f"cover-{size}.jpg"
            cover.write_bytes(b"synthetic cover")
            return {"covers": [cover.name]}

        self.client.run.side_effect = audible
        files, warnings = self.run_job()
        self.assertEqual(len(files), 1)
        self.assertTrue(warnings)
        self.client.run.reset_mock()
        files, warnings = self.run_job()
        self.assertEqual([path.name for path in files], ["Sample Book - Cover 500.jpg", "Sample Book - Cover 252.jpg"])
        self.assertFalse(warnings)
        self.assertEqual(self.client.run.call_args.kwargs["options"]["coverSizes"], [252])
