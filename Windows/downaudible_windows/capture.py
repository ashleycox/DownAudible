"""Reproduce the manual captures and an offline Windows smoke test."""

import logging
import os
import traceback
from datetime import datetime, timedelta, timezone
from io import BytesIO
from pathlib import Path
from shutil import copyfile
from time import monotonic

import wx

from .audible_dialogs import (
    ANDROID_BROWSER,
    ENTER_CREDENTIALS,
    WEB_BROWSER,
    DeviceRegistrationDialog,
    ImportAccountDialog,
    SignInDialog,
    VerificationDialog,
    WidevineDialog,
)
from .audible_tools import CatalogDialog
from .audiobookshelf import UploadBook, UploadEntry, UploadTarget
from .audiobookshelf_views import ShelfUploadsDialog
from .book_file_views import BookCopyConversionDialog, BookFilesDialog, BookFilesMissingDialog
from .desktop import LINUX
from .helpbook import build_help
from .insights import (
    ListeningStatisticsDialog,
    QualityAuditDialog,
    QualityRow,
    TitleCheckDialog,
)
from .jobs import demo_audio
from .library import HIDDEN_TITLES, IGNORED_TITLES, LibraryFilterDialog
from .library_catalog import HIDDEN_BOOKS, IGNORED_BOOKS, SKIP_CONFIRMATIONS
from .library_management import PendingBackupsDialog, book_rule_dialog
from .media import LocalAudio, MediaInput
from .media_views import ArchiveVerificationDialog, BookEditor
from .portable_archive import AudioGroup, Member, Title, load_index, prepare_player, save_index
from .portable_archive_views import ArchiveBrowser
from .reading_views import AnnotationsDialog, GoodreadsDialog
from .refusal import RetryAfter
from .download_presets import built_in_settings, preset_values
from .settings_views import PAGES, PresetEditor, SettingsDialog, SetupDialog, place_dialog, reset_settings_dialog
from .state import write_json
from .transfer_views import DownloadDialog, restore_download_defaults_dialog, retry_folder_dialog

LOG = logging.getLogger(__name__)


def capture_window(window, destination, region=None):
    wx.YieldIfNeeded()
    if os.name == "nt":
        return _print_windows_window(window, destination, region)
    rect = region or window.GetScreenRect()
    if rect.width <= 0 or rect.height <= 0:
        raise RuntimeError("The capture window is not visible.")
    # wx.ScreenDC on GTK can retain the first frame across successive captures.
    # Read the mapped window again for each view, even when the same dialog is reused.
    import gi
    gi.require_version("Gdk", "3.0")
    from gi.repository import Gdk

    surface = Gdk.get_default_root_window()
    pixels = Gdk.pixbuf_get_from_window(surface, rect.x, rect.y, rect.width, rect.height)
    if pixels is None or pixels.get_width() != rect.width or pixels.get_height() != rect.height:
        raise RuntimeError(f"{destination.name} is outside the visible desktop")
    pixels.savev(str(destination), "png", [], [])


def _print_windows_window(window, destination, region=None):
    import ctypes
    from ctypes import wintypes

    from PIL import Image

    class BitmapInfo(ctypes.Structure):
        _fields_ = [("size", wintypes.DWORD), ("width", wintypes.LONG), ("height", wintypes.LONG),
                    ("planes", wintypes.WORD), ("bit_count", wintypes.WORD), ("compression", wintypes.DWORD),
                    ("image_size", wintypes.DWORD), ("x_ppm", wintypes.LONG), ("y_ppm", wintypes.LONG),
                    ("colors", wintypes.DWORD), ("important_colors", wintypes.DWORD), ("palette", wintypes.DWORD)]

    def bind(library, name, result, *arguments):
        function = getattr(library, name)
        function.restype = result
        function.argtypes = arguments
        return function

    user, gdi = ctypes.windll.user32, ctypes.windll.gdi32
    hwnd = window.GetHandle()
    rect = wintypes.RECT()
    get_rect = bind(user, "GetWindowRect", wintypes.BOOL, wintypes.HWND, ctypes.POINTER(wintypes.RECT))
    if not get_rect(hwnd, ctypes.byref(rect)):
        raise OSError("Could not determine the window bounds.")
    width, height = rect.right - rect.left, rect.bottom - rect.top
    get_dc = bind(user, "GetDC", wintypes.HDC, wintypes.HWND)
    release_dc = bind(user, "ReleaseDC", ctypes.c_int, wintypes.HWND, wintypes.HDC)
    compatible_dc = bind(gdi, "CreateCompatibleDC", wintypes.HDC, wintypes.HDC)
    create_bitmap = bind(gdi, "CreateCompatibleBitmap", wintypes.HBITMAP, wintypes.HDC, ctypes.c_int, ctypes.c_int)
    select = bind(gdi, "SelectObject", wintypes.HGDIOBJ, wintypes.HDC, wintypes.HGDIOBJ)
    delete = bind(gdi, "DeleteObject", wintypes.BOOL, wintypes.HGDIOBJ)
    delete_dc = bind(gdi, "DeleteDC", wintypes.BOOL, wintypes.HDC)
    print_window = bind(user, "PrintWindow", wintypes.BOOL, wintypes.HWND, wintypes.HDC, wintypes.UINT)
    get_pixels = bind(gdi, "GetDIBits", ctypes.c_int, wintypes.HDC, wintypes.HBITMAP, wintypes.UINT,
                      wintypes.UINT, ctypes.c_void_p, ctypes.POINTER(BitmapInfo), wintypes.UINT)
    screen = get_dc(None)
    context = compatible_dc(screen)
    bitmap = create_bitmap(screen, width, height)
    original = select(context, bitmap)
    try:
        if not print_window(hwnd, context, 2):
            raise OSError("Windows could not render the requested app window.")
        select(context, original)
        info = BitmapInfo(40, width, -height, 1, 32, 0, width * height * 4)
        pixels = ctypes.create_string_buffer(width * height * 4)
        if get_pixels(screen, bitmap, 0, height, pixels, ctypes.byref(info), 0) != height:
            raise OSError("Could not read the rendered Windows window.")
        image = Image.frombytes("RGB", (width, height), pixels.raw, "raw", "BGRX")
        frame = wintypes.RECT()
        border = bind(ctypes.windll.dwmapi, "DwmGetWindowAttribute", ctypes.c_long, wintypes.HWND,
                      wintypes.DWORD, ctypes.c_void_p, wintypes.DWORD)
        if not region and border(hwnd, 9, ctypes.byref(frame), ctypes.sizeof(frame)) == 0:
            coordinates = (frame.left - rect.left, frame.top - rect.top, frame.right - rect.left, frame.bottom - rect.top)
            if 0 <= coordinates[0] < coordinates[2] <= width and 0 <= coordinates[1] < coordinates[3] <= height:
                image = image.crop(coordinates)
        if region:
            x, y = region.x - rect.left, region.y - rect.top
            image = image.crop((x, y, x + region.width, y + region.height))
        image.save(destination)
    finally:
        select(context, original)
        delete(bitmap)
        delete_dc(context)
        release_dc(None, screen)


def _fixture_frame(frame):
    work = wx.Display(wx.Display.GetFromWindow(frame)).GetClientArea()
    size = (min(work.width - 30, 1200), min(work.height - 24, 700))
    frame.SetSize(size)
    frame.SetPosition((work.x + (work.width - size[0]) // 2, work.y + 10))
    frame.Raise()
    frame.SetFocus()
    return work


def _in_front(dialog, work):
    width, height = dialog.GetSize()
    width, height = min(width, work.width - 12), min(height, work.height - 12)
    dialog.SetSize((width, height))
    dialog.SetPosition((work.x + (work.width - width) // 2, work.y + (work.height - height) // 2))
    dialog.Show()
    dialog.Raise()
    return dialog


# Detail views use the actual rows, including their labels and trailing buttons.
# Keep the bounds independent of display scaling, font size and platform.
DETAILS = {
    "download-format": ("Downloads", "Audible source format", "Prefer whole-book downloads"),
    "download-extras": ("Downloads", "Download companion PDFs", "Save annotations as JSON"),
    "conversion-chapters": ("Conversion", "Output format and chapters", "Copy chapter audio when possible"),
    "files-destination": ("Files", "Destination", "Keep library data with audiobooks"),
    "files-template": ("Files", "Folder template", "Restore Default Template"),
    "files-naming": ("Files", "Filename rules", "If a file is already saved"),
    "jobs-limits": ("Jobs", "Limits and progress", "Request timeout (seconds)"),
    "jobs-log": ("Jobs", "Log", "Use Default Location"),
    "notifications-sound": ("Notifications", "Transfer Events", "Queue Finished sound"),
}


def detail_bounds(page, first, last):
    children = list(page.GetChildren())

    def find(label):
        return next(child for child in children if isinstance(child, (wx.StaticText, wx.CheckBox, wx.Button))
                    and " ".join(child.GetLabelText().split()).rstrip(":") == label)

    start, end = find(first), find(last)
    page.Scroll(0, max(0, start.GetPosition().y - page.inset) // page.GetScrollPixelsPerUnit()[1])
    wx.YieldIfNeeded()
    margin = page.FromDIP(8)
    top = max(0, start.GetPosition().y - margin)
    bottom = end.GetRect().Bottom + margin
    # A row label can be shorter than its input field.
    for field, label in page.field_labels.items():
        if label is start:
            top = max(0, field.GetPosition().y - margin)
        if label is end:
            bottom = field.GetRect().Bottom + margin
    if bottom > page.GetClientSize().height + margin:
        raise RuntimeError(f"{last} is below the visible page")
    return wx.Rect(margin, top, page.GetClientSize().width - 2 * margin,
                   min(page.GetClientSize().height, bottom) - top)


def capture_popup(show, destination):
    """Read only the native popup owned by the capture process, then dismiss it."""
    errors = []

    def save():
        try:
            if LINUX:
                import gi
                gi.require_version("Gtk", "3.0")
                gi.require_version("Gdk", "3.0")
                from gi.repository import Gdk, Gtk

                menu = next(window for window in Gtk.Window.list_toplevels()
                            if window.get_mapped() and window.get_window_type() == Gtk.WindowType.POPUP
                            and isinstance(window.get_child(), Gtk.Menu))
                surface = menu.get_window()
                pixbuf = Gdk.pixbuf_get_from_window(surface, 0, 0, surface.get_width(), surface.get_height())
                pixbuf.savev(str(destination), "png", [], [])
            else:
                import ctypes
                from ctypes import wintypes
                from PIL import ImageGrab

                user = ctypes.windll.user32
                hwnd = user.FindWindowW("#32768", None)
                pid = wintypes.DWORD()
                user.GetWindowThreadProcessId(hwnd, ctypes.byref(pid))
                if pid.value != os.getpid():
                    raise RuntimeError("The app menu is not visible")
                rect = wintypes.RECT()
                if not user.GetWindowRect(hwnd, ctypes.byref(rect)):
                    raise OSError("Could not read the menu bounds")
                ImageGrab.grab((rect.left, rect.top, rect.right, rect.bottom), all_screens=True).save(destination)
        except Exception as error:
            errors.append(error)
        finally:
            if LINUX:
                wx.UIActionSimulator().Char(wx.WXK_ESCAPE)
            else:
                ctypes.windll.user32.EndMenu()

    # PopupMenu runs its own event loop until dismissal.
    timer = wx.CallLater(500, save)
    try:
        show()
    finally:
        timer.Stop()
    if errors:
        raise errors[0]
    if not destination.is_file():
        raise RuntimeError(f"Could not open {destination.stem}")


def run_capture(frame, directory, smoke=None):
    directory.mkdir(parents=True, exist_ok=True)
    work = _fixture_frame(frame)
    if wx.Platform == "__WXGTK__":
        frame.settings["archive_root"] = "/home/demo/Audiobooks"
        wx.ToolTip.Enable(False)

    def fail(error):
        LOG.exception("Manual capture failed", exc_info=error)
        (directory / "capture-error.txt").write_text(traceback.format_exc(), encoding="utf-8")
        frame.Close()

    def prepare():
        local = frame.data_dir / "Sample Audio" / "Demo Book 3.m4b"
        local = demo_audio(frame.tools.ffmpeg, local, "Demo Book 3")
        frame.settings.setdefault("matches", {}).setdefault("demo-account", {})["DEMO000003"] = [str(local)]
        now = datetime.now(timezone.utc).isoformat()
        demo_jobs = [
            dict(id=str(index), kind=kind, title=f"Demo Book {index}", status=status,
                 detail=detail, progress=None, files=[str(local)] if index == 1 else [],
                 book=frame.library.books[index - 1], account_id="demo-account",
                 options={"downloadAudio": kind == "Download"})
            for index, (kind, status, detail) in enumerate([
                ("Download", "Completed", "Audio and companion files saved"),
                ("Download", "Failed", "The connection ended before the download finished."),
                ("Conversion", "Interrupted", "Retry to resume this job."),
                ("Download", "Warning", "Companion PDF unavailable."),
            ], 1)
        ]
        frame.queue.state["current"] = {"id": "capture", "date": now, "jobs": demo_jobs, "settings": frame.queue_settings()}
        return local

    try:
        synthetic_audio = prepare()
        frame.show_workspace(0)
    except Exception as error:
        fail(error)
        return

    def library_search():
        frame.library.search.SetValue("Demo Book 3")
        frame.library.focus_search()
        return frame

    def selected_library():
        frame.library.list.Select(0)
        frame.library.list.Focus(0)
        return frame

    demo_accounts = frame.settings["audible_accounts"]
    demo_account = frame.settings["audible_account"]

    def all_accounts_library():
        frame.library.all_accounts = True
        frame.library.update_accounts()
        frame.library.show_cached_catalogue()
        return frame

    def single_account_library():
        frame.library.all_accounts = False
        frame.library.update_accounts()
        frame.library.show_cached_catalogue()

    def library_changes():
        sample = frame.library.catalogue.get(demo_account)
        previous = sample["changes"]
        sample["changes"] = [{"change": "Added", "title": "Demo Book 6"},
                             {"change": "No longer listed", "title": "Demo Book 9"}]
        try:
            return frame.library.library_changes_dialog()
        finally:
            sample["changes"] = previous

    def pending_backups():
        sample = frame.library.catalogue.get(demo_account)
        previous_pending = sample["pending"]
        previous_ignored = frame.settings[IGNORED_BOOKS]
        sample["pending"] = {book["asin"]: book["title"] for book in sample_books[3:]}
        frame.settings[IGNORED_BOOKS] = {demo_account: {sample_books[4]["asin"]: sample_books[4]["title"]}}
        try:
            return PendingBackupsDialog(frame, frame.library)
        finally:
            frame.settings[IGNORED_BOOKS] = previous_ignored
            sample["pending"] = previous_pending
            frame.library.catalogue.entries[demo_account] = sample

    title_filter_state = {}

    def filtered_titles(scope):
        library = frame.library
        title_filter_state.update(filters=library.filters.copy(), selected={book["asin"] for book in library.selected_books()},
                                  rules={key: frame.settings[key] for key in (HIDDEN_BOOKS, IGNORED_BOOKS)})
        for key, indices in ((HIDDEN_BOOKS, (0, 1)), (IGNORED_BOOKS, (0, 2))):
            frame.settings[key] = {demo_account: {sample_books[i]["asin"]: sample_books[i]["title"] for i in indices}}
        library.set_filter("visibility", scope)
        for index in range(library.list.GetItemCount()):
            library.list.Select(index)
        library.list.Focus(0)
        library.list.SetFocus()
        library.update_status()
        return frame

    def restore_title_filter():
        library = frame.library
        frame.settings.update(title_filter_state["rules"])
        library.filters = title_filter_state["filters"]
        library.render()
        for index, book in enumerate(library.list.rows):
            library.list.Select(index, book["asin"] in title_filter_state["selected"])
        library.update_status()

    def library_status():
        previous = frame.settings[IGNORED_BOOKS]
        frame.settings[IGNORED_BOOKS] = {demo_account: {sample_books[4]["asin"]: sample_books[4]["title"]}}
        try:
            return frame.library.show_library_status()
        finally:
            frame.settings[IGNORED_BOOKS] = previous

    def preset_editor():
        choices = built_in_settings("M4B + MP3 by chapter", frame.settings["download"])
        return PresetEditor(frame, frame, "Demo Player", preset_values(*choices), False)

    def download_options():
        dialog = DownloadDialog(frame, [sample_books[1]])
        dialog.SetSize(dialog.FromDIP((700, 760)))
        dialog.destination.ChangeValue("/home/demo/Audiobooks" if LINUX else r"C:\Audiobooks")
        dialog.apply_preset("M4B + MP3 by chapter")
        return dialog

    def edit_metadata():
        from .maintenance_views import metadata_dialog
        return metadata_dialog(frame, sample_books[0], {})[0]

    def archive_completeness():
        from .maintenance_views import ArchiveReview
        outputs = [dict(id="primary", label="M4B · One file")]
        rows = [dict(asin=book["asin"], title=book["title"], original=i < 3, needOriginal=i >= 3,
                     pdf=i == 0, hasPDF=i in (0, 2), needPDF=i == 2, retired=i == 5, plus=False,
                     ignored=False, removedOn="2026-10-02" if i == 5 else "", missing=["primary"] if i else [],
                     audio=[], choices={}, estimatedBytes=195000000 if i else 0)
                for i, book in enumerate(sample_books[:6])]
        return ArchiveReview(frame, dict(outputs=outputs, profile=dict(books=sample_books)), rows)

    def files_settings():
        previous = frame.settings["archive_root"]
        try:
            frame.settings["archive_root"] = "/home/demo/Audiobooks" if wx.Platform == "__WXGTK__" else r"D:\Audiobooks"
            return SettingsDialog(frame, "Files")
        finally:
            frame.settings["archive_root"] = previous

    def general_settings():
        previous = frame.settings[SKIP_CONFIRMATIONS]
        frame.settings[SKIP_CONFIRMATIONS] = {HIDDEN_BOOKS: True}
        try:
            dialog = SettingsDialog(frame, "General")
            width = 1100 if wx.Platform == "__WXGTK__" else 800
            place_dialog(dialog, frame, (width, 800), (460, 320))
            return dialog
        finally:
            frame.settings[SKIP_CONFIRMATIONS] = previous

    def signed_out_library():
        frame.settings["audible_accounts"] = []
        frame.settings["audible_account"] = None
        frame.library.signed_in = False
        frame.library.update_accounts()
        frame.library.show_cached_catalogue()
        return frame

    def restore_login():
        frame.settings["audible_accounts"] = demo_accounts
        frame.settings["audible_account"] = demo_account
        frame.library.signed_in = True
        frame.library.update_accounts()
        frame.library.show_cached_catalogue()

    def reset_library():
        frame.library.search.ChangeValue("")
        frame.library.render()

    def failed_library():
        frame.library.books = []
        frame.library.render()
        frame.library.show_fetch_error("Could not reach Audible. Check your connection and try again.")
        return frame

    def restore_library():
        frame.library.books = sample_books
        frame.library._fetch_error = False
        frame.library._fetch_message = ""
        frame.library.update_visibility()
        frame.library.render()

    def empty_accounts():
        accounts = frame.settings["audible_accounts"]
        frame.settings["audible_accounts"] = []
        try:
            return frame.library.manage_accounts()
        finally:
            frame.settings["audible_accounts"] = accounts

    def sign_in(method=WEB_BROWSER):
        dialog = SignInDialog(frame, frame.library)
        dialog.method.SetSelection(method)
        dialog.sync_method()
        if method != ENTER_CREDENTIALS:
            dialog.open_browser()
        return dialog

    def sign_in_verification():
        from PIL import Image, ImageDraw, ImageFont

        picture = Image.new("RGB", (285, 85), "#f7f6f0")
        drawing = ImageDraw.Draw(picture)
        drawing.line((6, 62, 279, 23), fill="#a0adb4", width=2)
        drawing.text((142, 42), "SAMPLE", anchor="mm", font=ImageFont.load_default(size=39), fill="#11293c")
        buffer = BytesIO()
        picture.save(buffer, format="PNG")
        return VerificationDialog(frame, "captcha", "https://example.com/verification", buffer.getvalue())

    def import_account():
        dialog = ImportAccountDialog(frame, frame.library)
        if LINUX:
            place_dialog(dialog, frame, (640, 560), (460, 320))
        dialog.password.SetValue("password12345")
        return dialog

    def import_open_audible():
        dialog = ImportAccountDialog(frame, frame.library)
        dialog.mode.SetSelection(ImportAccountDialog.OPEN_AUDIBLE)
        dialog.sync_mode()
        dialog.path.ChangeValue("/home/demo/OpenAudible/credentials.json" if LINUX else r"C:\Demo\OpenAudible\credentials.json")
        dialog.load_profiles()
        return dialog

    def activation():
        dialog = frame.library.audible_tools()
        dialog.tabs.SetSelection(1)
        dialog.fetch_activation()
        return dialog

    def title_check():
        account = demo_accounts[0]
        return TitleCheckDialog(frame, frame.library.client, account, sample_books[2],
                                frame.library.title_offer_options(account))

    def quality_audit():
        account = demo_accounts[0]
        sample = sample_books[2]
        dialog = QualityAuditDialog(frame, frame.library.client, account, [(sample, [synthetic_audio])],
                                    frame.library.title_offer_options(account), lambda _books: None)
        # Present a completed audit with a comparable pair of stereo audio sources.
        dialog.checked(([QualityRow(sample, "AAC LC · 64 kbps · 2 channels",
                                    "AAX · AAC-LC · 128 kbps · 2 channels", True)], ""))
        dialog.unbusy()
        dialog.table.Select(0)
        dialog.update_queue()
        return dialog

    def listening_statistics():
        dialog = ListeningStatisticsDialog(frame, frame.library.client, demo_accounts[0], demo_accounts)
        dialog.start_year.SetValue(2025)
        dialog.load()
        return dialog

    def annotations():
        return AnnotationsDialog(frame, frame.library.client, demo_accounts[0]["id"], sample_books[2],
                                 frame.library.library_options(), account_name=demo_accounts[0]["name"])

    def goodreads():
        return GoodreadsDialog(frame, [
            dict(sample_books[0], isbn="9781234567897", isFinished=True),
            dict(sample_books[1], percentComplete=42),
            dict(sample_books[2], asin="", isbn=None),
        ])

    def converter():
        frame.show_converter()
        frame.converter.add_paths([synthetic_audio])
        return frame

    def converter_source():
        frame.settings["save_beside_source"] = True
        frame.show_converter()
        frame.converter.sync_settings()
        return select_output()

    def restore_destination():
        frame.settings["save_beside_source"] = False
        frame.converter.sync_settings()

    def book_editor():
        book = frame.library.books[2]
        return BookEditor(frame, [synthetic_audio], book=book)

    def book_chapter_repair():
        chapter_file = synthetic_audio.with_name("Demo Book 3 Chapters.json")
        write_json(chapter_file, {"content_metadata": {"chapter_info": {
            "runtime_length_ms": 4000, "brandIntroDurationMs": 1000, "brandOutroDurationMs": 1000,
            "chapters": [{"start_offset_ms": 0, "length_ms": 4000, "title": "Chapter 1"}],
        }}})
        dialog = book_editor()

        def apply_when_ready(attempts=20):
            if dialog.layout and not dialog.work.running:
                dialog._repair_chapters(file=str(chapter_file), separate=True)
            elif attempts:
                wx.CallLater(75, apply_when_ready, attempts - 1)

        wx.CallLater(100, apply_when_ready)
        return dialog

    def select_output():
        if not frame.converter.files:
            frame.show_converter()
            frame.converter.files.extend(frame.tools.scan(synthetic_audio))
            frame.converter._render_files({synthetic_audio})
            frame.converter.status.SetLabel(frame.converter._file_count())
        frame.converter.list.SetFocus()
        frame.converter.list.Select(0)
        frame.converter.refresh_actions()
        return frame

    reveal_file = frame.show_file

    def converter_cue():
        select_output()
        frame.show_file = lambda _path: None
        frame.converter.export_cue()
        return frame

    def restore_cue():
        frame.show_file = reveal_file
        frame.set_status("Ready")

    def converter_aax():
        frame.show_converter()
        fixture = synthetic_audio.with_name("Demo Book 4.aax")
        frame.converter.files.append(LocalAudio(fixture, "aax", None, "Demo Book 4", "Demo Author 2", 2340))
        frame.converter._render_files({fixture})
        frame.converter.status.SetLabel(frame.converter._file_count())
        frame.converter.activation.SetValue("12345678")
        return frame

    def restore_converter():
        frame.converter.activation.ChangeValue("")
        frame.converter.remove()

    def import_review():
        from .archive import ArchiveLayout
        from .audio_import import Choice
        from .audio_import_views import ReviewDialog
        from .media import LocalAudio
        book = sample_books[2]
        item = LocalAudio(Path("/home/demo/New Audio/Demo Book 3.m4b" if LINUX else r"C:\Books\New Audio\Demo Book 3.m4b"), "m4b", book["asin"], book["title"], None, None)
        choice = Choice([item], [], book["asin"], "Audible identifier", True, False)
        return ReviewDialog(frame, [choice], {book["asin"]: book}, ArchiveLayout(Path("/home/demo/Audiobooks" if LINUX else r"C:\Books\Audiobooks")))

    def multiple(page="Conversion"):
        original = frame.settings["conversion"]
        frame.settings["conversion"] = dict(original, additional=[
            dict(original, format="mp3", chapter_mode="separate", output_id="second")])
        try:
            return SettingsDialog(frame, page)
        finally:
            frame.settings["conversion"] = original

    def mp3_settings():
        original = frame.settings["conversion"]
        frame.settings["conversion"] = dict(original, format="mp3", mp3_bitrate_mode="variable")
        try:
            return SettingsDialog(frame, "Conversion")
        finally:
            frame.settings["conversion"] = original

    def archive_report():
        return ArchiveVerificationDialog(frame, frame.library.books,
                                         lambda cancel: {"DEMO000003": [synthetic_audio]},
                                         on_repair=lambda books: False)

    def open_archive():
        root = synthetic_audio.parent
        audio = Member(synthetic_audio.name, synthetic_audio.stat().st_size)
        title = Title("DEMO000003", "Demo Book 3", ["Demo Author 2"], "uk",
                      [AudioGroup("converted", [audio])], [])
        save_index(root, [title])
        return ArchiveBrowser(frame.archive_tools, root, load_index(root))

    def copy_archive_preview():
        destination = frame.data_dir / "Sample Player"
        destination.mkdir(exist_ok=True)
        parts = [synthetic_audio.with_name(f"Demo Book 3 Part {number}.m4b") for number in (1, 2)]
        for part in parts:
            copyfile(synthetic_audio, part)
        plan = prepare_player(destination, [
            ("DEMO000003", "Demo Book 3", ["Demo Author 2"], parts),
            ("DEMO000004", "Demo Book 4", ["Demo Author 2"], []),
        ])
        wx.CallAfter(frame.archive_tools.confirm_copies, "Copy to Device or Drive", "Copy Files", destination, plan)
        return frame

    def book_files():
        book = next(book for book in frame.library.books if book["asin"] == "DEMO000003")
        archived = frame.data_dir / "Audiobooks"
        alternate = frame.data_dir / "Additional Copies"
        archived.mkdir(exist_ok=True)
        alternate.mkdir(exist_ok=True)
        original = archived / "Demo Book 3.m4a"
        single = archived / "Demo Book 3.m4b"
        edited = alternate / "Demo Book 3 (edited).m4b"
        for file in (original, single, edited):
            copyfile(synthetic_audio, file)
        parts = frame.tools.convert([MediaInput(synthetic_audio)], alternate,
                                    {"format": "mp3", "chapter_mode": "separate"},
                                    metadata={"title": "Demo Book 3"})
        missing = archived / "Demo Book 3 - Companion.pdf"
        for index, (root, groups) in enumerate((
            (archived, {"audio": [original], "conversion": [single], "pdf": [missing]}),
            (alternate, {"conversion": parts, "edited": [edited]}),
        )):
            files = [file for group in groups.values() for file in group]
            write_json(frame.data_dir / "Receipts" / f"book-files-demo-{index}.json", {
                "account_id": demo_account, "asin": book["asin"], "root": str(root),
                "groups": {role: list(map(str, paths)) for role, paths in groups.items()},
                "sizes": {str(file): file.stat().st_size for file in files if file.is_file()},
                "managed_files": list(map(str, files)),
            })
        dialog = BookFilesDialog(frame, book)
        selected = next(index for index, group in enumerate(dialog.groups) if group.format == "MP3")
        dialog.copies.Select(selected)
        dialog.copies.Focus(selected)
        dialog.show_group()
        return dialog

    def book_copy_conversion():
        dialog = BookCopyConversionDialog(frame, frame)
        dialog.format.SetStringSelection("MP3")
        dialog.chapters.SetSelection(1)
        return dialog

    def book_files_missing():
        book = next(book for book in frame.library.books if book["asin"] == "DEMO000003")
        archive = frame.data_dir / "Earlier Copies"
        archive.mkdir(exist_ok=True)
        original = archive / "Demo Book 3.m4b"
        copyfile(synthetic_audio, original)
        moved = frame.data_dir / "Moved Files"
        moved.mkdir(exist_ok=True)
        original.replace(moved / original.name)
        write_json(frame.data_dir / "Receipts" / "book-files-moved.json", {
            "account_id": demo_account, "asin": book["asin"], "root": str(archive),
            "groups": {"conversion": [str(original)]}, "sizes": {str(original): synthetic_audio.stat().st_size},
        })
        groups = [group for group in frame.book_files.groups(book) if original in group.missing_files]
        return BookFilesMissingDialog(frame, groups)

    def retry_activation():
        frame.show_transfers()
        dialog = frame.transfers.activation_dialog()
        dialog.SetValue("12345678")
        return dialog

    def pacing_settings():
        original = frame.settings["daily_download_limit"]
        frame.settings["daily_download_limit"] = {"scope": "all", "unit": "books", "quantity": 10}
        try:
            return SettingsDialog(frame, "Jobs")
        finally:
            frame.settings["daily_download_limit"] = original

    transfers = frame.queue.state["current"]["jobs"]

    def paced_transfers():
        resumes = datetime.now().astimezone() + timedelta(hours=2)
        jobs = transfers[:1] + [dict(transfers[1], status="Waiting", pacing_until=resumes.timestamp(),
                                     detail=f"Daily limit reached. Resumes {resumes:%d %b %Y at %H:%M}.")]
        frame.queue.state["current"]["jobs"] = jobs
        frame.show_transfers()
        return frame

    def restore_transfers():
        frame.queue.state["current"]["jobs"] = transfers

    def refused_transfers():
        retry = datetime.now().astimezone() + timedelta(minutes=15)
        jobs = transfers[:1] + [dict(transfers[1], status="Waiting", refusal_until=retry.timestamp(),
                                     detail=RetryAfter(retry.timestamp(), "Audible is receiving too many requests.").detail())]
        frame.queue.state["current"]["jobs"] = jobs
        frame.show_transfers()
        return frame

    def shelf_settings():
        previous = frame.settings["audiobookshelf"]
        frame.settings["audiobookshelf"] = {
            "server": "https://books.example.com", "library_id": "sample", "folder_id": "audiobooks",
            "library_name": "Audiobooks", "folder_name": "/audiobooks", "auto_upload": True, "include_pdf": False,
        }
        try:
            dialog = multiple("Audiobookshelf")
            dialog.pages[PAGES.index("Audiobookshelf")].shelf.token.SetValue("example-api-token")
            return dialog
        finally:
            frame.settings["audiobookshelf"] = previous

    def shelf_uploads():
        target = UploadTarget("https://books.example.com", "sample", "audiobooks", "Audiobooks", "/audiobooks")
        queue = frame.audiobookshelf
        queue.configure(target, "")
        date = datetime.now(timezone.utc).timestamp()
        queue.entries = [
            UploadEntry("demo-failed", target, UploadBook.prepare(frame.library.books[1], [synthetic_audio]), False,
                        date, "Failed", "DownAudible could not reach Audiobookshelf."),
            UploadEntry("demo-sent", target, UploadBook.prepare(frame.library.books[2], [synthetic_audio]), False,
                        date, "Sent", "Sent to server"),
        ]
        return ShelfUploadsDialog(frame, position=place_dialog)

    def restore_shelf():
        frame.audiobookshelf.entries = []
        frame.configure_audiobookshelf()

    def export_account():
        tools = frame.library.audible_tools()
        def modal():
            tools.export_account()
        wx.CallAfter(modal)
        return tools

    sample_books = frame.library.books
    def transfer_selection(index):
        frame.show_transfers()
        for row in range(frame.transfers.list.GetItemCount()):
            frame.transfers.list.Select(row, row == index)
        frame.transfers.list.Focus(index)
        return frame

    def compact_transfer_view():
        # Keep the toolbar, all example rows and the batch summary together.
        frame.SetSize((frame.GetSize().width, frame.FromDIP(410)))

    def active_transfers():
        compact_transfer_view()
        frame.queue.state["current"]["jobs"] = [
            transfers[0], dict(transfers[1], status="Running", progress=0.65, detail="Downloading audio"),
            dict(transfers[2], status="Waiting", detail="Waiting to convert")]
        return transfer_selection(1)

    def restore_active():
        restore_transfers()
        _fixture_frame(frame)

    def history():
        compact_transfer_view()
        previous = datetime.now(timezone.utc) - timedelta(days=1)
        batch = dict(frame.queue.state["current"], date=previous.isoformat(), id="previous", jobs=transfers[:2])
        frame.queue.state["history"].insert(0, batch)
        frame.transfers.active_batch = batch["id"]
        return transfer_selection(1)

    def restore_history():
        frame.queue.state["history"].pop(0)
        frame.transfers.active_batch = None
        frame.transfers.refresh()
        _fixture_frame(frame)

    def settings_detail(name):
        page = DETAILS[name][0]
        if page == "Files":
            return files_settings()
        if page == "Notifications":
            previous = frame.settings["notifications"]
            try:
                frame.settings["notifications"] = dict(previous, downloadCompleted={"delivery": "both", "sound": "custom"},
                                                       conversionCompleted={"delivery": "soundOnly", "sound": "softBell"},
                                                       bookFinished={"delivery": "soundOnly", "sound": "brightPing"})
                return SettingsDialog(frame, page)
            finally:
                frame.settings["notifications"] = previous
        dialog = SettingsDialog(frame, page)
        form = dialog.pages[PAGES.index(page)]
        if name == "conversion-chapters":
            form.setters["chapter_mode"]("separate")
            form.sync_output()
        if name == "jobs-log":
            form.setters["log_level"]("errors")
        return dialog

    def bar_menu(title, child=None):
        bar = frame.GetMenuBar()
        index = bar.FindMenu(title)
        label = bar.GetMenuLabel(index)
        menu = bar.Remove(index)
        try:
            if child:
                item = menu.FindItemById(menu.FindItem(child))
                position = menu.GetMenuItems().index(item)
                menu.Remove(item)
                try:
                    frame.PopupMenu(item.GetSubMenu(), (60, 60))
                finally:
                    menu.Insert(position, item)
            else:
                frame.PopupMenu(menu, (60, 60))
        finally:
            bar.Insert(index, menu, label)

    def actions_menu(populate):
        menu = wx.Menu()
        try:
            populate(menu)
            frame.PopupMenu(menu, (60, 60))
        finally:
            menu.Destroy()

    def preset_menu(dialog):
        dialog.presets = {"Demo Player": preset_values(*built_in_settings("M4B + MP3 by chapter", frame.settings["download"]))}
        event = wx.CommandEvent()
        event.SetEventObject(dialog)
        dialog.manage_presets(event)

    def prompt(action):
        wx.CallAfter(action)
        return frame

    popups = {
        "file-menu": lambda _: bar_menu("File"),
        "view-menu": lambda _: bar_menu("View"),
        "help-menu": lambda _: bar_menu("Help"),
        "tools-menu": lambda _: bar_menu("Tools"),
        "download-menu": lambda _: bar_menu("Audiobooks", "Download"),
        "library-actions": lambda _: bar_menu("Audiobooks"),
        "transfer-actions": lambda _: bar_menu("Downloads"),
        "library-sort-menu": lambda _: frame.library.show_sort(),
        "account-actions": lambda _: actions_menu(frame.library.populate_account_actions),
        "converter-file-menu": lambda _: actions_menu(frame.populate_conversion_menu),
        "transfer-recovery-menu": lambda _: frame.transfers.show_actions(),
        "transfer-output-menu": lambda _: frame.transfers.show_actions(),
        "download-manage-presets-menu": preset_menu,
        "library-ignored-menu": lambda _: frame.library.context_menu(wx.ContextMenuEvent()),
        "library-book-files-menu": lambda _: actions_menu(
            lambda menu: frame.library.populate_selected_book_actions(menu, [sample_books[2]])),
    }

    extra_actions = [
        *[(name, selected_library, None, 300) for name in (
            "file-menu", "view-menu", "help-menu", "tools-menu", "library-actions", "download-menu",
            "library-sort-menu", "account-actions", "library-book-files-menu")],
        ("library-ignored-menu", lambda: filtered_titles(IGNORED_TITLES), restore_title_filter, 350),
        ("library-saved-view", lambda: prompt(lambda: frame.library.prompt_view_name(
            "Save Current View", {}, "Books for the journey")), None, 450),
        ("library-tags", lambda: prompt(lambda: frame.library.edit_tags(
            [dict(sample_books[0], tags=["Travel", "Fiction"])])), None, 450),
        ("download-manage-presets-menu", download_options, None, 400),
        ("download-restart", lambda: DownloadDialog(frame, sample_books[:1], {
            "restart": True, "destination": "/home/demo/Audiobooks" if LINUX else r"D:\Audiobooks"},
            "Restart Incomplete Downloads"), None, 400),
        ("download-conversion", download_options, None, 400),
        ("files-template-preview", download_options, None, 400),
        *[(name, lambda name=name: settings_detail(name), None, 400) for name in DETAILS],
        ("converter-file-menu", select_output, None, 350),
        ("transfer-actions", lambda: transfer_selection(1), None, 350),
        ("transfer-recovery-menu", lambda: transfer_selection(1), None, 350),
        ("transfer-output-menu", lambda: transfer_selection(0), None, 350),
        ("transfers-active", active_transfers, restore_active, 400),
        ("transfer-history", history, restore_history, 400),
    ]
    setup_heights = {"General": 710, "Downloads": 920, "Conversion": 810, "Files": 905, "Jobs": 820, "Library": 450}

    def setup_page(page):
        dialog = SetupDialog(frame, PAGES.index(page))
        place_dialog(dialog, frame, (850, setup_heights[page]), (460, 320))
        return dialog

    if LINUX:
        extra_actions.extend((f"setup-{page.lower()}", lambda page=page: setup_page(page), None, 400)
                             for page in setup_heights)

    actions = [
        ("library", selected_library, None, 350),
        ("library-all-accounts", all_accounts_library, single_account_library, 350),
        ("library-changes", library_changes, None, 350),
        ("library-pending-backups", pending_backups, None, 350),
        ("library-hidden-filter", lambda: filtered_titles(HIDDEN_TITLES), restore_title_filter, 350),
        ("library-ignored-filter", lambda: filtered_titles(IGNORED_TITLES), restore_title_filter, 350),
        ("library-manage-book-files", book_files, None, 350),
        ("library-book-files-conversion", book_copy_conversion, None, 350),
        ("library-book-files-missing", book_files_missing, None, 350),
        ("library-title-confirmation", lambda: book_rule_dialog(frame, HIDDEN_BOOKS, sample_books[:1])[0], None, 350),
        ("library-ignore-confirmation", lambda: book_rule_dialog(frame, IGNORED_BOOKS, sample_books[:3])[0], None, 350),
        ("library-search", library_search, reset_library, 350),
        ("library-filter", lambda: LibraryFilterDialog(frame, "authors", "Author", "Demo Au",
                                                       ["Demo Author 1", "Demo Author 2"]), None, 350),
        ("library-signed-out", signed_out_library, restore_login, 400),
        ("library-load-error", failed_library, restore_library, 350),
        ("setup-welcome", lambda: SetupDialog(frame), None, 350),
        ("setup-accounts", lambda: SetupDialog(frame, PAGES.index("Accounts")), None, 350),
        ("setup-finish", lambda: SetupDialog(frame, len(PAGES)), None, 350),
        ("update-choice", frame.update_choice_dialog, None, 350),
        ("update-available", lambda: frame.update_available_dialog("1.2.3", True), None, 350),
        ("accounts-empty", empty_accounts, None, 350),
        ("accounts", frame.library.manage_accounts, None, 350),
        ("accounts-device", lambda: DeviceRegistrationDialog(frame, frame.library, demo_accounts[0], "demo",
                                                               {"kind": "android", "name": "Demo Device",
                                                                "marketplace": "uk", "serialSuffix": "F123"}), None, 350),
        ("accounts-widevine", lambda: WidevineDialog(frame, frame.library, demo_accounts[0]), None, 350),
        ("sign-in-browser", lambda: sign_in(), None, 350),
        ("sign-in-android", lambda: sign_in(ANDROID_BROWSER), None, 350),
        ("sign-in-credentials", lambda: sign_in(ENTER_CREDENTIALS), None, 350),
        ("sign-in-verification", sign_in_verification, None, 350),
        ("import-account", import_account, None, 600),
        ("import-openaudible", import_open_audible, None, 600),
        ("library-status", library_status, None, 450),
        ("download-options", download_options, None, 400),
        ("retry-folder", lambda: retry_folder_dialog(frame, "/media/Books/Audiobooks", ["/home/demo/Audiobooks"])
         if wx.Platform == "__WXGTK__" else retry_folder_dialog(frame, r"D:\Audiobooks", [r"C:\Audiobooks"]), None, 350),
        ("download-preset-editor", preset_editor, None, 400),
        ("download-restore-defaults", lambda: restore_download_defaults_dialog(frame), None, 350),
        ("download-visible-results", lambda: frame.bulk_download_dialog("Download Visible Results", 3), None, 400),
        ("audible-wishlist", frame.library.wishlist, None, 700),
        ("audible-catalogue", lambda: CatalogDialog(frame, frame.library.client, frame.library.active_account_id), None, 700),
        ("audible-activation", activation, None, 750),
        ("audible-export", export_account, None, 750),
        ("audible-title-check", title_check, None, 750),
        ("audible-quality-audit", quality_audit, None, 450),
        ("audible-listening-statistics", listening_statistics, None, 750),
        ("audible-annotations", annotations, None, 750),
        ("library-goodreads-export", goodreads, None, 450),
        ("converter", converter, None, 800),
        ("converter-selected", select_output, None, 350),
        ("converter-source", converter_source, restore_destination, 400),
        ("converter-cue", converter_cue, restore_cue, 750),
        ("converter-aax", converter_aax, restore_converter, 350),
        ("book-editor", book_editor, None, 900),
        ("book-chapter-repair", book_chapter_repair, None, 2200),
        ("book-editor-download", lambda: BookEditor(frame, [], book=frame.library.books[4]), None, 350),
        ("metadata", edit_metadata, None, 400),
        ("archive-completeness", archive_completeness, None, 400),
        ("archive-verification", archive_report, None, 900),
        ("archive-open", open_archive, None, 400),
        ("archive-copy-preview", copy_archive_preview, None, 400),
        ("transfers", lambda: (frame.show_transfers(), frame)[1], None, 450),
        ("transfers-pacing", paced_transfers, restore_transfers, 400),
        ("transfers-refusal", refused_transfers, restore_transfers, 400),
        ("retry-activation", retry_activation, None, 350),
        ("settings-files", files_settings, None, 400),
        ("settings-general", general_settings, None, 400),
        ("reset-settings", lambda: reset_settings_dialog(frame), None, 350),
        *[(f"settings-{page.lower()}", lambda page=page: SettingsDialog(frame, page), None, 400)
          for page in PAGES if page not in {"General", "Files", "Audiobookshelf"}],
        ("settings-audiobookshelf", shelf_settings, None, 400),
        ("audiobookshelf-uploads", shelf_uploads, restore_shelf, 400),
        ("jobs-pacing", pacing_settings, None, 400),
        ("conversion-mp3", mp3_settings, None, 400),
        ("conversion-multiple", multiple, None, 400),
        ("library-import", import_review, None, 400),
    ]
    actions.extend(extra_actions)
    if requested := os.environ.get("DOWNAUDIBLE_CAPTURE_NAMES", "").split():
        actions = [action for action in actions if action[0] in requested]
    modal_titles = {
        "audible-export": "Export Encrypted Account File",
        "archive-copy-preview": "Copy to Device or Drive",
        "library-saved-view": "Save Current View",
        "library-tags": "Tags",
    }

    def next_action():
        if not actions:
            (directory / "capture-complete.txt").write_text("Manual captures used synthetic data.\n", encoding="utf-8")
            if smoke:
                run_smoke(frame, smoke)
            else:
                frame.Close()
            return
        name, create, complete, delay = actions.pop(0)
        try:
            window = create()
            if window is not frame:
                if wx.Platform == "__WXGTK__" and isinstance(window, SettingsDialog) and name != "settings-general":
                    place_dialog(window, frame, (1100, 900 if name == "settings-files" else 830), (460, 320))
                if not LINUX and name in {"settings-notifications", "notifications-sound", "settings-files"}:
                    place_dialog(window, frame, (850, 820), (460, 320))
                if name == "download-restart":
                    place_dialog(window, frame, (790, 940 if LINUX else 760), (460, 320))
                _in_front(window, work)
                if name in DETAILS:
                    page, first, last = DETAILS[name]
                    form = window.pages[PAGES.index(page)]
                    bounds = detail_bounds(form, first, last)
                if name in {"download-conversion", "files-template-preview"}:
                    form = window.form
                    if name == "files-template-preview":
                        form.Scroll(0, form.GetScrollRange(wx.VERTICAL))
                    else:
                        form.Scroll(0, 0)
        except Exception as error:
            fail(error)
            return

        deadline = monotonic() + 25

        def save():
            try:
                target = window
                if name in modal_titles:
                    target = next(item for item in wx.GetTopLevelWindows()
                                  if item.IsShown() and item.GetTitle() == modal_titles[name])
                    _in_front(target, work)
                if name == "book-editor" and target.sections.GetItemCount():
                    target.sections.CheckItem(0, False)
                if name == "book-chapter-repair" and not target.chapter_repair:
                    if monotonic() < deadline and target.status.GetLabel().startswith("Checking"):
                        wx.CallLater(250, save)
                        return
                    raise RuntimeError(target.status.GetLabel())
                if name == "archive-verification" and target.issues:
                    target.select_all()
                if name == "audible-catalogue" and target.list.GetItemCount():
                    target.list.Select(target.list.GetItemCount() - 1)
                if name == "audible-annotations" and target.table.GetItemCount() > 1:
                    target.table.Select(1)
                    target.show_detail()
                destination = directory / f"{name}.png"
                if name in popups:
                    capture_popup(lambda: popups[name](target), destination)
                else:
                    region = None
                    if name in {"transfers-active", "transfer-history"}:
                        region = frame.transfers.GetScreenRect()
                    if name in DETAILS or name in {"download-conversion", "files-template-preview"}:
                        origin = form.ClientToScreen((0, 0))
                        if name in DETAILS:
                            rect = bounds
                        elif name == "files-template-preview":
                            top = window.template.GetPosition().y - 6
                            rect = wx.Rect(0, top, form.GetClientSize().width, window.preview.GetRect().Bottom - top + 5)
                        else:
                            top = window.output_format.GetPosition().y - 6
                            rect = wx.Rect(0, top, form.GetClientSize().width, window.edit_conversions.GetRect().Bottom - top + 5)
                        rect.Offset(origin)
                        region = rect
                    capture_window(target, destination, region)
                if target is not window:
                    target.EndModal(wx.ID_CANCEL)
                if window is not frame:
                    for key, value in list(frame.library._windows.items()):
                        if window is value:
                            del frame.library._windows[key]
                    if isinstance(window, ShelfUploadsDialog):
                        window.timer.Stop()
                    window.Hide()
                    window.Destroy()
                if complete:
                    complete()
            except Exception as error:
                fail(error)
                return
            wx.CallLater(90, next_action)
        wx.CallLater(max(delay, 750) if wx.Platform == "__WXGTK__" else delay, save)
    next_action()


def run_smoke(frame, report):
    report.parent.mkdir(parents=True, exist_ok=True)
    results = {}
    deadline = monotonic() + 45

    def conclude(error=None):
        if error:
            results["error"] = str(error)
            LOG.error("Smoke test failed: %s", error)
        write_json(report, results)
        frame.Close()

    try:
        results["platform"] = wx.Platform
        assert len(frame.library.visible_books()) == 6
        frame.library.search.SetValue("Demo Book 3")
        assert len(frame.library.visible_books()) == 1
        frame.library.search.SetValue("")
        results["library_filter"] = True
        bar = frame.GetMenuBar()
        view = bar.GetMenu(bar.FindMenu("View"))
        book_menu = bar.GetMenu(bar.FindMenu("Audiobooks"))
        selected = book_menu.FindItemById(book_menu.FindItem("Selected Books")).GetSubMenu()
        for selection in (False, True):
            frame.library.list.Select(0, selection)
            frame.ProcessEvent(wx.MenuEvent(wx.wxEVT_MENU_OPEN, 0, view))
            copy_title = selected.FindItemById(selected.FindItem("Copy Title"))
            assert copy_title.IsEnabled() == selection
        results["live_menu_actions"] = True
        if not frame.transfers.rows:
            assert not any(item.IsEnabled() for item in frame._transfer_commands.values())
            results["empty_queue_commands_disabled"] = True
        files = bar.GetMenu(bar.FindMenu("File"))
        for title, shortcut in (("Import Audiobooks from Folder…", "Ctrl+Shift+F"),
                                ("Re-scan Files for Changes", "Ctrl+Shift+R")):
            command = files.FindItemById(files.FindItem(title))
            assert command and command.GetItemLabel().endswith(shortcut), title
        results["file_shortcuts"] = True
        from .state import DEFAULT_CONVERSION
        frame.settings["conversion"] = DEFAULT_CONVERSION.copy()
        with SettingsDialog(frame, "Conversion") as settings:
            assert settings.notebook.GetPageCount() == len(PAGES)
            conversion = settings.pages[PAGES.index("Conversion")]
            assert not conversion.conversions.IsShown()
            conversion.add_output()
            assert conversion.conversions.IsShown() and conversion.conversions.GetCount() == 2
            conversion.select_output(0)
            assert settings.conversion_values()["format"] == "m4b"
            conversion.select_output(1)
            settings.notebook.SetSelection(PAGES.index("Audiobookshelf"))
            shelf = settings.pages[PAGES.index("Audiobookshelf")]
            assert shelf.upload.GetCount() == 2 and "MP3" in shelf.upload.GetString(1)
            shelf.upload.SetSelection(1)
            profile = settings.conversion_values()
            profile["upload_id"] = shelf.upload_ids[shelf.upload.GetSelection()]
            frame.settings["conversion"] = profile
            conversion.remove_output()
            assert not conversion.conversions.IsShown()
        results["settings_pages"] = len(PAGES)
        manual = frame.resource_dir / "Manual"
        build_help(manual if manual.is_dir() else Path(__file__).parents[1] / "Manual",
                   frame.data_dir / "Help", linux=LINUX)
        results["manual_pages"] = len(list((frame.data_dir / "Help").glob("help-*.html")))
        frame.settings["archive_root"] = str(frame.data_dir / "Smoke Archive")
        source = frame.data_dir / "Sample Audio" / "Synthetic Audiobook.m4b"
        demo_audio(frame.tools.ffmpeg, source, "Synthetic Audiobook")
        results["generated_audio"] = bool(frame.tools.probe(source).audio)
        frame.enqueue_books([frame.library.books[1]], {"convert": True, "downloadChapters": True})
    except Exception as error:
        conclude(error)
        return

    def poll():
        try:
            if frame.queue.active and monotonic() < deadline:
                wx.CallLater(200, poll)
                return
            current = frame.queue.snapshot()["current"]
            jobs = current["jobs"] if current else []
            if not jobs or jobs[0]["status"] != "Completed":
                raise RuntimeError(jobs[0]["detail"] if jobs else "The synthetic download was not queued.")
            first = jobs[0]
            outputs = [Path(file) for file in first["files"]]
            formats = {file.suffix.casefold() for file in outputs if file.is_file()}
            assert {".m4a", ".m4b", ".json"} <= formats, formats
            audio = next(path for path in outputs if path.suffix == ".m4b")
            probe = frame.tools.probe(audio)
            assert probe.audio.get("codec_name") == "aac"
            from .audiobookshelf import archive_upload
            from .book_files import archive_receipts
            tracks = [path for path in outputs if path.suffix == ".mp3"]
            assert len(tracks) == 3, tracks
            assert all(frame.tools.probe(path).audio.get("codec_name") == "mp3" for path in tracks)
            selected = archive_upload(frame.library.books[1], archive_receipts(frame.data_dir),
                                      Path(frame.settings["archive_root"]), conversion_id=profile["upload_id"])
            assert [Path(file.path) for file in selected.files] == tracks, selected
            results["mp3_chapters_for_upload"] = len(tracks)
            results["download_conversion_and_chapters"] = True
            results["queue_persisted"] = (frame.data_dir / "Queue.json").is_file()
            conclude()
        except Exception as error:
            conclude(error)
    wx.CallLater(150, poll)
