"""Native Settings and Setup share these controls."""

from contextlib import ExitStack, contextmanager
from copy import deepcopy
from pathlib import Path
from uuid import uuid4

import wx
from wx.lib.wordwrap import wordwrap

from .localization import LANGUAGES, preference, tr
from .desktop import LINUX, SEPARATOR, TRASH
from .archive import ArchiveLayout
from .audio_import_views import can_review, review
from .audiobookshelf_views import ShelfSettings
from .download_presets import BUILT_IN_PRESETS, matching_preset, preset_values, validate_conversions
from .library_catalog import SKIP_CONFIRMATIONS
from .preset_views import PresetActions, confirmation_dialog, restore_download_defaults_dialog
from .media import SAMPLE_RATES, ConversionOptions
from .notification_sounds import import_notification_sound
from .pacing import MAX_LIMIT, DownloadLimit
from .purchase_dates import (
    parse_purchase_date,
    purchase_date_options,
    purchase_date_text,
)
from .state import (
    DEFAULT_FOLDER_TEMPLATE, DEFAULT_CONVERSION, DEFAULT_DOWNLOAD, conversion_outputs, output_id, output_formats, output_labels,
    FEEDBACK_EVENTS, write_json,
    OPEN_AFTER_SAVING,
    native_folder_template, restore_preferences,
)

PAGES = ("General", "Accounts", "Library", "Downloads", "Conversion", "Files", "Jobs", "Notifications", "Audiobookshelf", "Automation", "Storage")

DOWNLOAD_CHOICES = (
    ("downloadAudio", tr("Download audio")), ("convert", tr("Convert audio")),
    ("keepOriginal", tr("Keep the original after conversion")),
    ("downloadPDF", tr("Download companion PDFs")), ("downloadCover", tr("Save cover images")),
    ("downloadChapters", tr("Save chapters as JSON")), ("downloadAnnotations", tr("Save annotations as JSON")),
)
DOWNLOAD_TOOLTIPS = {
    "downloadAudio": tr("Save audiobook audio. Turn this off to save only the companion files you select."),
    "convert": tr("Convert downloaded audio using the current Conversion settings."),
    "keepOriginal": tr("Save the original Audible audio alongside the converted copy."),
    "downloadPDF": tr("Save any PDF Audible supplies with the book."),
    "downloadCover": tr("Save cover art as a separate image file."),
    "downloadChapters": tr("Save Audible’s chapter list as a separate JSON file."),
    "downloadAnnotations": tr("Save the account’s notes and bookmarks for the book as JSON."),
}
COVER_SIZES = (252, 315, 360, 408, 500, 558, 570, 882, 900, 1215)
DELIVERIES = [("off", tr("Off")), ("notificationOnly", tr("Notification Only")),
              ("soundOnly", tr("Sound Only")), ("both", tr("Both"))]


def labeled(control, text):
    name = text.replace("&", "")
    control.SetName(name)
    if wx.Platform == "__WXMSW__":
        control.SetAccessibleName(name)
    return control


def wrap_text(control, text, width):
    dc = wx.ClientDC(control)
    dc.SetFont(control.GetFont())
    control.SetLabel(wordwrap(text, width, dc))


def place_dialog(dialog, parent, preferred, minimum):
    display = wx.Display.GetFromWindow(parent)
    work = wx.Display(0 if display == wx.NOT_FOUND else display).GetClientArea()
    margin = dialog.FromDIP(24)
    available_width = max(1, work.width - margin)
    available_height = max(1, work.height - margin)
    width = min(dialog.FromDIP(preferred[0]), available_width)
    height = min(dialog.FromDIP(preferred[1]), available_height)
    dialog.SetMinSize((
        min(dialog.FromDIP(minimum[0]), width),
        min(dialog.FromDIP(minimum[1]), height),
    ))
    dialog.SetSize((width, height))
    dialog.CentreOnParent()
    x, y = dialog.GetPosition()
    dialog.SetPosition((
        max(work.x, min(x, work.x + work.width - width)),
        max(work.y, min(y, work.y + work.height - height)),
    ))


@contextmanager
def save_settings_changes(frame):
    settings = frame.settings
    before = deepcopy(settings)
    login_changed = False
    try:
        yield
        background = settings.get("background")
        if background and background.get("login") != before.get("background", {}).get("login"):
            from .background import login
            login(frame)
            login_changed = True
        frame.save_settings()
        converter_keys = ("conversion", "archive_root", "save_beside_source")
        if getattr(frame, "converter", None) and any(before.get(key) != settings.get(key) for key in converter_keys):
            frame.converter.sync_settings()
        if getattr(frame, "background", None):
            frame.background.apply()
    except Exception:
        for key in settings.keys() - before.keys():
            del settings[key]
        for key, value in before.items():
            current = settings.get(key)
            if isinstance(current, dict) and isinstance(value, dict):
                current.clear()
                current.update(value)
            else:
                settings[key] = value
        if login_changed:
            login(frame)
        raise


def reset_settings_dialog(parent):
    return confirmation_dialog(
        parent, tr("Restore All Settings?"), tr("Restore All Settings"),
        tr("This removes custom presets and extra conversions, resets preferences and turns off automation "
        "and startup at login. Unsaved settings will be discarded. You can’t undo this.\n\n"
        "Your accounts, Audiobookshelf connection, library, files, storage location and transfer history stay in place."))


def reset_settings(frame):
    if (frame._moving or frame._maintenance or frame.queue.pending or frame.library._refresh_request
            or (frame.store and frame.store.read_only)
            or any(entry["status"] in {"Waiting", "Uploading"} for entry in frame.audiobookshelf.snapshot())):
        raise ValueError(tr("Open a writable library and finish active jobs and uploads first."))
    if frame.store:
        frame.store.verify()
    with save_settings_changes(frame):
        restore_preferences(frame.settings)
    frame.converter.activation.ChangeValue("")
    frame.library.restore_sort()
    frame.library.update_accounts()


class Form(wx.ScrolledWindow):
    def __init__(self, parent, *, bordered=False):
        border = wx.BORDER_SIMPLE if bordered else wx.BORDER_NONE
        super().__init__(parent, style=wx.HSCROLL | wx.VSCROLL | wx.TAB_TRAVERSAL | border)
        self.SetScrollRate(self.FromDIP(16), self.FromDIP(16))
        self.layout = wx.BoxSizer(wx.VERTICAL)
        self.SetSizer(self.layout)
        self.bindings = []
        self.setters = {}
        self.field_labels = {}
        self.rows = []
        self.notes = []
        self.inset = self.FromDIP(14)
        self.row_gap = self.FromDIP(8)
        self.content_width = None

    def heading(self, title):
        label = wx.StaticText(self, label=title)
        label.SetFont(label.GetFont().Bold())
        gap = self.FromDIP(16) if self.layout.GetItemCount() else self.inset
        self.layout.AddSpacer(gap)
        self.layout.Add(label, 0, wx.LEFT | wx.RIGHT, self.inset)

    def note(self, message):
        item = wx.StaticText(self, label=message)
        self.notes.append((item, message))
        self.add_row(item, wx.EXPAND)
        return item

    def add_row(self, item, flags=0):
        self.layout.AddSpacer(self.row_gap)
        self.layout.Add(item, 0, flags | wx.LEFT | wx.RIGHT, self.inset)

    def row(self, name, control, *trailing, expand=True, accessible_label=None):
        label = name.GetLabel()
        row = wx.BoxSizer(wx.HORIZONTAL)
        fields = wx.WrapSizer(wx.HORIZONTAL, wx.REMOVE_LEADING_SPACES)
        label_item = row.Add(name, 0, wx.ALIGN_CENTER_VERTICAL)
        field_item = row.Add(fields, 1, wx.ALIGN_CENTER_VERTICAL)
        fields.Add(labeled(control, accessible_label or label), int(expand), wx.ALIGN_CENTER_VERTICAL)
        for item in trailing:
            fields.Add(item, 0, wx.LEFT | wx.ALIGN_CENTER_VERTICAL, self.FromDIP(6))
        self.field_labels[control] = name
        self.rows.append((row, name, label, label_item, field_item))
        self.add_row(row, wx.EXPAND)
        return control

    def show_field(self, control, show):
        self.field_labels[control].Show(show)
        control.Show(show)

    def check(self, data, key, label):
        item = wx.CheckBox(self, label=label)
        item.SetValue(bool(data.get(key)))
        self.add_row(item)
        self.setters[key] = item.SetValue
        self.bindings.append((data, key, item.GetValue))
        return item

    def choice(self, data, key, label, choices):
        values, names = zip(*choices, strict=True)
        caption = wx.StaticText(self, label=label)
        control = self.row(caption, wx.Choice(self, choices=names))
        control.SetSelection(values.index(data[key]) if data.get(key) in values else 0)
        self.setters[key] = lambda value: control.SetSelection(values.index(value) if value in values else 0)
        self.bindings.append((data, key, lambda: values[control.GetSelection()]))
        return control

    def number(self, data, key, label, low, high, *, accessible_label=None):
        # Windows uses the preceding static label for the spin control's edit field.
        caption = wx.StaticText(self, label=label)
        initial = max(low, min(high, int(data.get(key, low))))
        control = wx.SpinCtrl(self, min=low, max=high, initial=initial)
        control.SetMinSize((max(self.FromDIP(108), control.GetBestSize().width) if LINUX else self.FromDIP(108), -1))
        self.row(caption, control, expand=False, accessible_label=accessible_label)
        self.bindings.append((data, key, control.GetValue))
        return control

    def text(self, data, key, label, *, getter=None, value=None):
        caption = wx.StaticText(self, label=label)
        control = self.row(caption, wx.TextCtrl(self, value=str(data.get(key, "") if value is None else value)))
        self.bindings.append((data, key, lambda: getter(control.GetValue()) if getter else control.GetValue()))
        return control

    def button(self, label, action):
        button = wx.Button(self, label=label)
        button.Bind(wx.EVT_BUTTON, lambda event: action())
        self.add_row(button)
        return button

    def choose_path(self, data, key, label, *, folder=False, wildcard=tr("All files") + " (*.*)|*.*"):
        caption = wx.StaticText(self, label=label)
        field = wx.TextCtrl(self, value=str(data.get(key, "")))
        choose = wx.Button(self, label=tr("Choose…"))
        choose.SetName(tr("Choose {0}", label))
        def browse(event):
            if folder:
                dialog = wx.DirDialog(self, label, defaultPath=field.GetValue(), style=wx.DD_DEFAULT_STYLE)
            else:
                dialog = wx.FileDialog(self, label, wildcard=wildcard, style=wx.FD_SAVE)
            with dialog:
                if dialog.ShowModal() == wx.ID_OK:
                    field.SetValue(dialog.GetPath())
        choose.Bind(wx.EVT_BUTTON, browse)
        self.row(caption, field, choose)
        self.bindings.append((data, key, field.GetValue))
        return field

    def apply(self):
        values = [(data, key, read()) for data, key, read in self.bindings]
        for data, key, value in values:
            data[key] = value

    def values_for(self, settings):
        return {**settings, **{key: read() for data, key, read in self.bindings if data is settings}}

    def complete(self):
        self.layout.AddSpacer(self.inset)
        self.Bind(wx.EVT_SIZE, self.resize_rows)
        self.fit_rows()

    def resize_rows(self, event):
        self.fit_rows()
        event.Skip()

    def fit_rows(self):
        width = max(self.FromDIP(100), self.GetClientSize().width - 2 * self.inset)
        if width == self.content_width:
            return
        self.content_width = width
        stacked = width < self.FromDIP(475)
        label_width = width if stacked else self.FromDIP(198)
        for row, name, label, label_item, field_item in self.rows:
            row.SetOrientation(wx.VERTICAL if stacked else wx.HORIZONTAL)
            name.SetMinSize(wx.DefaultSize)
            wrap_text(name, label, label_width)
            if not stacked:
                name.SetMinSize((label_width, -1))
            label_item.SetFlag(wx.BOTTOM if stacked else wx.RIGHT | wx.ALIGN_CENTER_VERTICAL)
            label_item.SetBorder(self.FromDIP(4 if stacked else 12))
            field_item.SetProportion(0 if stacked else 1)
            field_item.SetFlag(wx.EXPAND if stacked else wx.ALIGN_CENTER_VERTICAL)
        for note, message in self.notes:
            wrap_text(note, message, width)
        self.Layout()
        self.FitInside()


class SettingsPage(Form, PresetActions):
    def __init__(self, parent, frame, title, *, preview_conversion=None, settings=None):
        super().__init__(parent)
        self.frame = frame
        self.settings = frame.settings if settings is None else settings
        self.title = title
        self.draft_conversion = None
        self.set_conversion = None
        self.preview_conversion = preview_conversion or (lambda: self.draft_conversion or self.settings["conversion"])
        self.SetName(tr(title))
        getattr(self, title.lower())()
        self.complete()

    def audiobookshelf(self):
        self.shelf = ShelfSettings(self)
        self.upload_picker()

    def upload_picker(self):
        self.upload_label = wx.StaticText(self, label=tr("Conversion to upload"))
        self.upload = self.row(self.upload_label, wx.Choice(self))
        self.update_uploads(self.settings["conversion"])

    def update_uploads(self, profile):
        selected = profile.get("upload_id", output_id(profile))
        self.upload_ids = [output_id(item) for item in conversion_outputs(profile)]
        self.upload.Set(output_labels(profile))
        self.upload.SetSelection(self.upload_ids.index(selected) if selected in self.upload_ids else wx.NOT_FOUND)
        self.show_field(self.upload, len(self.upload_ids) > 1 or selected not in self.upload_ids)
        self.Layout()
        self.FitInside()

    def general(self):
        self.heading(tr("Language"))
        self.language_home = getattr(getattr(self.frame, "store", None), "home", self.frame.data_dir)
        self.language = {"code": preference(self.language_home)}
        self.choice(self.language, "code", tr("App language"),
                    [("system", tr("Follow system language")), *LANGUAGES.items()])
        self.note(tr("Quit and reopen DownAudible to apply the language change."))
        self.heading(tr("Software Update"))
        if LINUX:
            self.button(tr("View Releases…"), self.frame.check_updates).SetToolTip(
                tr("View releases on GitHub. Update your source checkout and run Linux/downaudible --setup."))
        else:
            self.windows_updates()
        config = self.settings["background"]
        self.heading(tr("Background and accessibility"))
        self.check(config, "login", tr("Start DownAudible at login"))
        self.check(config, "hidden", tr("Start in the system tray without opening a window"))
        self.check(config, "tray", tr("Keep running in the system tray on close or Exit"))
        self.check(config, "speak", tr("Speak transfer progress"))
        self.number(config, "spoken", tr("Seconds between announcements"), 15, 300)
        self.button(tr("Clear Cache…"), self.frame.clear_cache).SetToolTip(
            tr("Clear file identities, dismissed scans and checksums. Keeps books, accounts and transfers."))
        self.heading(tr("Interface"))
        self.check(self.settings, "show_help_tags", tr("Show Tooltips")).SetToolTip(
            tr("Show descriptions when you point to DownAudible controls.")
        )
        def reset_confirmations():
            self.frame.guard(self.frame.library.reset_book_rule_confirmations)
            reset.Enable(bool(self.settings.get(SKIP_CONFIRMATIONS)))

        reset = self.button(tr("Reset Confirmations"), reset_confirmations)
        reset.SetToolTip(tr("Ask again before hiding titles or ignoring their downloads."))
        reset.Enable(bool(self.settings.get(SKIP_CONFIRMATIONS)))
        self.button(tr("Restore All Settings…"), self.confirm_reset).SetToolTip(
            tr("Restore preferences and remove custom presets. You’ll be asked to confirm."))

    def save_language(self):
        # This is an app preference shared by all libraries on this desktop.
        code = self.language["code"]
        if code != preference(self.language_home):
            write_json(self.language_home / "Language.json", code)

    def windows_updates(self):
        checking = self.check(self.settings, "check_updates", tr("Check for updates automatically"))
        checking.SetToolTip(tr("Periodically check for a new version of DownAudible."))
        install = self.check(self.settings, "install_updates", tr("Install updates automatically"))
        publisher = bool(self.frame.update_publisher())
        install.Enable(publisher and checking.IsChecked())
        install.SetToolTip(tr("Automatically install verified updates when DownAudible exits. A signed Windows installation is required."))

        def update_checking(event):
            install.Enable(publisher and checking.IsChecked())
            self.update_choice_made = True

        self.update_choice_made = self.settings["update_choice_made"]
        self.bindings.append((self.settings, "update_choice_made", lambda: self.update_choice_made))
        checking.Bind(wx.EVT_CHECKBOX, update_checking)
        self.button(tr("Check for Updates…"), self.frame.check_updates).SetToolTip(tr("Check for a new version now."))

    def confirm_reset(self):
        with reset_settings_dialog(self) as dialog:
            if dialog.ShowModal() != wx.ID_OK:
                return
        try:
            reset_settings(self.frame)
            self.language["code"] = "system"
            self.save_language()
        except (OSError, ValueError) as error:
            wx.MessageBox(str(error), tr("Could Not Restore Settings"), wx.OK | wx.ICON_ERROR, self)
            return
        # Discard any drafts that would otherwise overwrite the restored settings.
        owner = wx.GetTopLevelParent(self)
        if isinstance(owner, SetupDialog):
            owner.configure()
        else:
            owner.EndModal(wx.ID_OK)

    def accounts(self):
        self.heading(tr("Audible Accounts"))
        self.note(tr("Manage saved accounts and choose the account to use in the Library."))
        self.button(tr("Manage Audible Accounts…"), self.frame.library.manage_accounts).SetToolTip(
            tr("Switch, rename, or remove a saved Audible account.")
        )
        self.button(tr("Add Account…"), self.frame.library.add_account).SetToolTip(tr("Sign in to another Audible account."))
        self.button(tr("Import Account…"), self.frame.library.import_account).SetToolTip(
            tr("Use a saved Audible CLI or OpenAudible sign-in.")
        )

    def library(self):
        api = self.settings["api"]
        self.heading(tr("Library requests"))
        self.choice(api, "podcasts", tr("Podcasts"), [("ignore", tr("Hide podcasts")), ("showSeries", tr("Show podcast series")),
                                                 ("resolveEpisodes", tr("Show individual episodes"))]).SetToolTip(
            tr("Hide podcasts or include podcast series or individual episodes when loading the library.")
        )
        self.number(api, "pageSize", tr("Items per request"), 10, 1000).SetToolTip(
            tr("Set the number of library titles requested at a time. DownAudible keeps loading matching titles.")
        )
        self.text(api, "purchaseStart", tr("Purchased on or after (YYYY-MM-DD)"),
                  value=purchase_date_text(api.get("purchaseStart")), getter=parse_purchase_date).SetToolTip(
            tr("Include purchases from the start of this date in your local time. Leave blank for no start date.")
        )
        self.text(api, "purchaseEnd", tr("Purchased on or before (YYYY-MM-DD)"),
                  value=purchase_date_text(api.get("purchaseEnd")), getter=parse_purchase_date).SetToolTip(
            tr("Include purchases through the end of this date in your local time. Leave blank for no end date.")
        )
        self.heading(tr("Browse"))
        help_text = tr("Check Audible when opening a library or switching accounts, then every 30 minutes while transfers are idle.")
        self.check(self.settings, "background_library_refresh", tr("Refresh libraries automatically")).SetToolTip(help_text)
        self.note(help_text)
        self.check(self.settings, "filter_suggestions", tr("Suggest values for library filters")).SetToolTip(
            tr("Offer titles, authors, and other matching values from the current library in filter fields.")
        )

    def downloads(self):
        self.heading(tr("Download presets"))
        self.add_preset_actions(self, PresetEditor)
        self.default_label = wx.StaticText(self)
        self.add_row(self.default_label, wx.EXPAND)
        self.heading(tr("Audio and companion files"))
        self.download_controls()
        self.cover_controls()
        self.update_default_label(self.settings["conversion"])

    def current_values(self):
        return self.values_for(self.settings["download"]), self.preview_conversion()

    def update_default_label(self, profile=None):
        name = matching_preset(self.preset_name, self.presets, self.values_for(self.settings["download"]),
                               profile or self.preview_conversion())
        self.default_label.SetLabelText(tr("Default preset: ") + (tr(name) if name in BUILT_IN_PRESETS else name or tr("Custom settings")))
        self.Layout()
        self.FitInside()

    def apply_audio_options(self, download, conversion):
        for key in DEFAULT_DOWNLOAD:
            self.setters[key](download[key])
        if self.set_conversion:
            self.set_conversion(conversion)
        else:
            self.draft_conversion = deepcopy(conversion)
        self.set_download_conversion_format(output_formats(conversion))
        self.update_download_controls()
        self.update_default_label(conversion)

    def write_presets(self, presets, *, changed=None, renamed=None):
        applied = changed and self.current_preset() == changed
        self.presets = presets
        self.presets_changed = True
        if applied:
            self.preset_name = renamed
            if renamed:
                self.apply_preset(renamed)
        self.update_default_label()
        return True

    def restore_defaults(self, _event=None):
        with restore_download_defaults_dialog(self, batch=False) as dialog:
            if dialog.ShowModal() == wx.ID_OK:
                self.preset_name = None
                self.apply_audio_options(DEFAULT_DOWNLOAD, DEFAULT_CONVERSION)

    def download_controls(self):
        download, api = self.settings["download"], self.settings["api"]
        controls = {}
        for key, label in DOWNLOAD_CHOICES:
            controls[key] = self.check(download, key, label)
            controls[key].SetToolTip(DOWNLOAD_TOOLTIPS[key])
        self.convert_downloads = controls["convert"]
        self.set_download_conversion_format(output_formats(self.settings["conversion"]))
        self.note(tr("Edit all outputs in Conversion settings. Changing these options leaves your saved presets intact."))
        audio_format = self.choice(
            api, "format", tr("Audible source format"),
            [("auto", tr("Auto")), ("preferAAX", tr("AAX with fallback")), ("aaxOnly", tr("AAX only")), ("aaxcOnly", "AAXC")],
        )
        audio_format.SetToolTip(tr("Auto compares available sources for each book at the selected quality."))
        quality = self.choice(
            api, "quality", tr("Download quality"), [("best", tr("Best")), ("high", tr("High")), ("normal", tr("Normal"))],
        )
        quality.SetToolTip(tr("Choose the audio quality DownAudible requests from Audible."))
        whole_book = self.check(api, "preferWholeBookDownloads", tr("Prefer whole-book downloads"))
        whole_book.SetToolTip(tr("Ask for the whole book before requesting individual parts."))
        chapters = self.choice(
            api, "chapterStyle", tr("Chapter file layout"), [("tree", tr("Nested chapters")), ("flat", tr("Flat chapter list"))],
        )
        chapters.SetToolTip(tr("Choose whether the chapter JSON has a flat list or nested chapter groups."))
        after = self.choice(download, "open_after_saving", tr("Open after saving"), [(key, tr(text)) for key, text in OPEN_AFTER_SAVING])
        after.SetToolTip(tr("Choose which saved audio to open in the app associated with its file format."))
        after.Bind(wx.EVT_CHOICE, lambda event: self.update_default_label())

        def update_controls(_event=None):
            audio_enabled = controls["downloadAudio"].IsChecked()
            for control in (audio_format, quality, whole_book, controls["convert"]):
                control.Enable(audio_enabled)
            controls["keepOriginal"].Enable(audio_enabled and controls["convert"].IsChecked())
            chapters.Enable(controls["downloadChapters"].IsChecked())

            if _event:
                self.update_default_label()

        self.update_download_controls = update_controls
        for control in controls.values():
            control.Bind(wx.EVT_CHECKBOX, update_controls)
        update_controls()

    def set_download_conversion_format(self, output_format):
        label = tr("Convert downloads to {0}", output_format.upper())
        self.convert_downloads.SetLabel(label)
        labeled(self.convert_downloads, label)

    def cover_controls(self):
        self.heading(tr("Cover sizes"))
        api = self.settings["api"]
        current = set(api.get("coverSizes", []))
        controls = wx.CheckListBox(self, choices=[f"{size} pixels" for size in COVER_SIZES],
                                   size=(-1, self.FromDIP(105)))
        labeled(controls, tr("Cover sizes"))
        controls.SetToolTip(tr("Request cover art at the selected sizes."))
        controls.SetCheckedItems([index for index, size in enumerate(COVER_SIZES) if size in current])
        self.add_row(controls, wx.EXPAND)
        self.bindings.append((api, "coverSizes", lambda: [COVER_SIZES[index] for index in controls.GetCheckedItems()]))
        def select_largest():
            controls.SetCheckedItems([])
            largest.Disable()

        largest = self.button(tr("Use Largest Available"), select_largest)
        largest.SetToolTip(tr("Clear specific cover sizes to request the largest available image."))
        largest.Enable(bool(controls.GetCheckedItems()))
        controls.Bind(wx.EVT_CHECKLISTBOX, lambda _event: largest.Enable(bool(controls.GetCheckedItems())))

    def preset(self):
        download = self.settings["download"]
        self.heading(tr("Audio and companion files"))
        checks = {key: self.check(download, key, label) for key, label in DOWNLOAD_CHOICES}
        for key, check in checks.items():
            check.SetToolTip(DOWNLOAD_TOOLTIPS[key])

        def enabled(event=None):
            audio = checks["downloadAudio"].IsChecked()
            checks["convert"].Enable(audio)
            checks["keepOriginal"].Enable(audio and checks["convert"].IsChecked())

        for key in ("downloadAudio", "convert"):
            checks[key].Bind(wx.EVT_CHECKBOX, enabled)
        enabled()
        self.choice(download, "open_after_saving", tr("Open after saving"), [(key, tr(text)) for key, text in OPEN_AFTER_SAVING])
        self.heading(tr("Conversions"))
        self.upload_picker()
        self.upload.Bind(wx.EVT_CHOICE, self.choose_upload)
        self.conversion()

    def choose_upload(self, event):
        self.upload_id = self.upload_ids[event.GetSelection()]

    def conversion(self):
        self.outputs = conversion_outputs(deepcopy(self.settings["conversion"]))
        self.active_output = 0
        self.upload_id = self.settings["conversion"].get("upload_id", output_id(self.outputs[0]))
        self.conversions = labeled(wx.ListBox(self, size=(-1, self.FromDIP(80))), tr("Conversions"))
        self.add_row(self.conversions, wx.EXPAND)
        self.conversions.Bind(wx.EVT_LISTBOX, lambda event: self.select_output(event.GetSelection()))
        self.button(tr("Add Conversion"), self.add_output).SetToolTip(tr("Create another output from the same source audio."))
        self.remove = self.button(tr("Remove Conversion"), self.remove_output)
        self.remove.SetToolTip(tr("Remove this conversion from future jobs. Saved audio stays in place."))
        profile = self.output_editor = self.outputs[0].copy()
        name = self.text(profile, "name", tr("Conversion name (optional)"))
        self.setters["name"] = lambda value: name.ChangeValue(value or "")
        self.heading(tr("Output format and chapters"))
        output_format = self.choice(profile, "format", tr("Output format"), [(value, value.upper()) for value in ("m4b", "m4a", "mp3")])
        output_format.SetToolTip(tr("Use M4B for audiobook players, M4A for general audio players, or MP3 for broad compatibility."))
        chapters = self.choice(profile, "chapter_mode", tr("Chapters"), [("single", tr("One file")), ("separate", tr("Separate chapter files"))])
        chapters.SetToolTip(tr("Save a single audiobook file or a separate file for each chapter."))
        markers = self.check(profile, "embed_chapters", tr("Keep chapter markers"))
        markers.SetToolTip(tr("Add chapter navigation when chapter information is available."))
        copy_chapters = self.check(profile, "copy_chapter_audio", tr("Copy chapter audio when possible"))
        copy_chapters.SetToolTip(tr("Split compatible AAC into chapter files without encoding it again."))
        self.heading(tr("Audio and metadata"))
        encoding = self.choice(profile, "audio_mode", tr("Encoding"),
                               [("automatic", tr("Copy audio when possible")), ("encode", tr("Always encode"))])
        encoding.SetToolTip(tr("Copy compatible source audio or encode a new audio stream."))
        mp3_mode = self.choice(profile, "mp3_bitrate_mode", tr("MP3 bitrate mode"),
                               [("automatic", tr("Automatic")), ("constant", tr("Constant (CBR)")), ("variable", tr("Variable (VBR)"))])
        mp3_mode.SetToolTip(tr("Choose how bitrate is set for MP3 exports."))
        quality_options = [(0, tr("Highest quality (V0)")), (2, tr("High quality (V2)")), (4, tr("Medium quality (V4)")),
                           (6, tr("Smaller file (V6)")), (8, tr("Smallest file (V8)"))]
        for level in range(1, 10, 2):
            quality_options.append((level, tr("Custom quality (V{0})", level)))
        quality = self.choice(profile, "mp3_quality", tr("MP3 variable bitrate quality"), quality_options)
        quality.SetToolTip(tr("Choose the quality of variable-bitrate MP3 audio. A lower number gives higher quality."))
        bitrate = self.choice(profile, "bitrate", tr("Bitrate"),
                              [(0, tr("Automatic")), *((kbps, f"{kbps} kbps") for kbps in (32, 48, 56, 64, 80, 96, 112, 128, 160, 192, 224, 256, 320))])
        bitrate.SetToolTip(tr("Choose how much data each second of encoded audio uses."))
        channels = self.choice(profile, "channels", tr("Channels"), [(0, tr("Match source")), (1, tr("Mono")), (2, tr("Stereo"))])
        channels.SetToolTip(tr("Keep source channels or encode as mono or stereo."))
        sample_rate = self.choice(profile, "sample_rate", tr("Sample rate"),
                                  [(0, tr("Match source")), *((hz, f"{hz / 1000:g} kHz") for hz in SAMPLE_RATES)])
        sample_rate.SetToolTip(tr("Keep the source sampling rate or choose one for your player."))
        warning = self.note(tr("Choose a lower bitrate or a higher sample rate for these audio settings."))
        self.check(profile, "preserve_metadata", tr("Keep book metadata")).SetToolTip(
            tr("Write details such as title, author, and narrator into the converted file.")
        )
        self.check(profile, "embed_artwork", tr("Embed cover image")).SetToolTip(
            tr("Include the cover image in the converted audio file.")
        )
        recycle = self.check(profile, "move_aax_to_trash", tr("Move converted local AAX files to the {0}", tr(TRASH)))
        recycle.SetToolTip(tr("Move the AAX source to the {0} after the complete MP3 export is saved.", tr(TRASH)))

        def sync_controls(event=None):
            selected = ConversionOptions.read(self.values_for(profile))
            single = selected.chapter_mode == "single"
            mp3 = selected.format == "mp3"
            markers.Enable(single)
            encoding.Enable(single)
            copy_chapters.Enable(selected.can_copy_chapter_audio)
            mp3_mode.Enable(mp3)
            quality.Enable(selected.variable_mp3)
            bitrate.Enable(not selected.variable_mp3)
            recycle.Enable(mp3)
            warning.Show(selected.has_incompatible_bitrate)
            self.outputs[self.active_output].update(self.values_for(profile))
            draft = self.output_profile()
            self.conversions.Set(output_labels(draft))
            if self.title == "Preset":
                self.update_uploads(draft)
            self.conversions.SetSelection(self.active_output)
            self.conversions.Show(len(self.outputs) > 1)
            self.remove.Show(len(self.outputs) > 1)
            self.Layout()
            self.FitInside()

        self.sync_output = sync_controls
        name.Bind(wx.EVT_TEXT, sync_controls)
        for control in (output_format, chapters, mp3_mode, quality, bitrate, channels, sample_rate):
            control.Bind(wx.EVT_CHOICE, sync_controls)
        sync_controls()

    def output_profile(self):
        outputs = deepcopy(self.outputs)
        outputs[self.active_output].update(self.values_for(self.output_editor))
        first = outputs[0]
        if len(outputs) > 1:
            first["additional"] = outputs[1:]
        if self.upload_id != output_id(first):
            first["upload_id"] = self.upload_id
        return first

    def load_profile(self, profile):
        self.outputs = conversion_outputs(deepcopy(profile))
        self.upload_id = profile.get("upload_id", output_id(profile))
        self.select_output(0, save=False)

    def select_output(self, index, save=True):
        if save:
            self.outputs[self.active_output].update(self.values_for(self.output_editor))
        self.active_output = index
        self.output_editor.clear()
        self.output_editor.update(self.outputs[index])
        for data, key, _ in self.bindings:
            if data is self.output_editor:
                self.setters[key](self.outputs[index].get(key, DEFAULT_CONVERSION.get(key)))
        self.sync_output()

    def add_output(self):
        self.outputs[self.active_output].update(self.values_for(self.output_editor))
        used = {(item["format"], item["chapter_mode"], item["bitrate"]) for item in self.outputs}
        fmt, mode, rate = next(((fmt, mode, rate) for rate in (0, 64, 96, 128, 192)
                                for fmt in ("mp3", "m4b", "m4a") for mode in ("separate", "single")
                                if (fmt, mode, rate) not in used), ("mp3", "single", 0))
        self.outputs.append(dict(DEFAULT_CONVERSION, format=fmt, chapter_mode=mode, bitrate=rate, output_id=uuid4().hex))
        self.select_output(len(self.outputs) - 1, save=False)
        self.conversions.SetFocus()

    def remove_output(self):
        if len(self.outputs) > 1:
            self.outputs.pop(self.active_output)
            self.select_output(max(0, self.active_output - 1), save=False)

    def automation(self):
        config = self.settings["background"]
        self.heading(tr("Automatic backups"))
        self.check(config, "purchases", tr("Download newly purchased books"))
        self.check(config, "plus", tr("Include new Audible Plus titles"))
        self.check(config, "convert", tr("Create missing conversions from saved audio"))
        self.note(tr("Checks the active account while DownAudible runs. Enable automatic library refresh for new titles. "
                  "Uses your download limits and the sounds and alerts in Notifications."))
        self.heading(tr("Schedule"))
        self.check(config, "schedule", tr("Restrict automatic jobs to these hours"))
        self.number(config, "start", tr("Start hour (0–23)"), 0, 23)
        self.number(config, "end", tr("End hour (0–23)"), 0, 23)
        self.note(tr("Uses local time. Equal hours allow all day. Jobs already running can finish."))
        self.number(config, "reserve", tr("Pause below free space (GB)"), 0, 10000)

        self.heading(tr("Status"))
        background = getattr(self.frame, "background", None)
        status = self.note(background.status if background else tr("Ready"))
        def check_now():
            if self.values_for(config) != config:
                if wx.MessageBox(tr("Save these automation settings and check now?"), tr("Check Now"),
                                 wx.YES_NO | wx.NO_DEFAULT | wx.ICON_QUESTION, self) != wx.YES:
                    return
                with save_settings_changes(self.frame):
                    config.update(self.values_for(config))
            background.check_now()
        button = self.button(tr("Check Now"), lambda: self.frame.guard(check_now))
        button.Enable(background is not None)
        if background:
            def refresh_status(event):
                message = background.status
                if self.notes[-1][1] != message:
                    self.notes[-1] = (status, message)
                    status.SetLabel(message)
                    self.Layout()
                event.Skip()
            status.Bind(wx.EVT_UPDATE_UI, refresh_status)

    def storage(self):
        config = self.settings["background"]
        self.heading(tr("Cleanup review"))
        self.check(config, "duplicates", tr("Find identical audio files by checksum"))
        self.check(config, "partials", tr("Include abandoned partial downloads"))
        self.check(config, "staged", tr("Include abandoned downloads and conversion sources"))
        self.check(config, "original_tags", tr("Include original audio from metadata edits"))
        self.number(config, "age", tr("Minimum age of temporary and recovery files (days)"), 1, 3650)
        self.note(tr("Review storage usage and select files to recycle. "
                  "Linked audio and unmatched books are protected."))
        def review_storage():
            from .maintenance_views import storage
            choices = self.values_for(config)
            self.frame.guard(storage, self.frame, choices)
        self.button(tr("Review Storage and Clean Up…"), review_storage)

    def rescan_files(self):
        if not can_review(self.frame):
            wx.MessageBox(tr("Select one loaded account and wait for transfers and library refreshes to finish before scanning."),
                          tr("Re-scan Files for Changes"), wx.OK | wx.ICON_INFORMATION, self)
            return
        if self.values_for(self.settings) != self.settings:
            with confirmation_dialog(self, tr("Save Files Settings?"), tr("Save and Scan"),
                                     tr("Save changes on the Files page before scanning? These changes will stay "
                                     "saved even if you cancel Settings later.")) as dialog:
                if dialog.ShowModal() != wx.ID_OK:
                    return
            try:
                with save_settings_changes(self.frame):
                    self.apply()
            except (OSError, ValueError) as error:
                wx.MessageBox(str(error), tr("Settings Could Not Be Saved"), wx.OK | wx.ICON_ERROR, self)
                return
        review(self.frame, parent=self)

    def files(self):
        self.heading(tr("Destination"))
        root = self.choose_path(self.settings, "archive_root", tr("Save to"), folder=True)
        root.SetToolTip(tr("Choose the folder where DownAudible saves audiobooks."))
        rescan = self.button(tr("Re-scan Files for Changes"), self.rescan_files)
        rescan.SetToolTip(tr("Check saved files and review unrecognised audiobooks in the Save to folder for the selected account."))
        rescan.Bind(wx.EVT_UPDATE_UI, lambda event: event.Enable(can_review(self.frame)))
        self.check(self.settings, "keep_library_together", tr("Keep library data with audiobooks")).SetToolTip(
            tr("Keep the catalogue and file records in DownAudible Library. Sign-ins stay on this PC."))
        folder = self.text(self.settings, "folder_template", tr("Folder template"),
                           value=native_folder_template(self.settings["folder_template"]), getter=native_folder_template)
        folder.SetToolTip(tr("Use a {0} between folder names. Tokens such as format, author, and title vary by book.", tr(SEPARATOR)))
        self.button(tr("Restore Default Template"), lambda: folder.SetValue(DEFAULT_FOLDER_TEMPLATE)).SetToolTip(
            tr("Restore DownAudible’s default folder template.")
        )
        self.heading(tr("Convert Files"))
        self.check(self.settings, "save_beside_source", tr("Save output beside the source file")).SetToolTip(
            tr("Use each source folder instead of the archive and folder template.")
        )
        self.check(self.settings, "keep_source_filename", tr("Keep the source filename")).SetToolTip(
            tr("Use the source name with the new extension and add numbers for separate chapters.")
        )
        self.heading(tr("Filename rules"))
        self.check(self.settings, "keep_aax_filename", tr("Keep Audible’s AAX filename")).SetToolTip(
            tr("Use the original filename supplied by Audible for a new AAX download when it fits the archive.")
        )
        self.text(self.settings, "filename_template", tr("Filename template")).SetToolTip(
            tr("Use book details and other template tokens in saved filenames.")
        )
        self.text(self.settings, "chapter_filename_template", tr("Chapter filename template")).SetToolTip(
            tr("Name exported chapter files with details such as the chapter number and title.")
        )
        self.choice(self.settings, "filename_style", tr("Name files by"),
                    [("unicode", tr("Title")), ("ascii", tr("Title (ASCII)")), ("asinUnicode", tr("ASIN and title")),
                     ("asinASCII", tr("ASIN and title (ASCII)")), ("asinOnly", tr("ASIN only"))]).SetToolTip(
            tr("Choose the default filename when the filename template is empty.")
        )
        self.number(self.settings, "max_filename_bytes", tr("Maximum filename length in bytes"), 40, 230).SetToolTip(
            tr("Limit the length of saved file names for compatibility with other devices.")
        )
        self.choice(self.settings, "filename_spaces", tr("Spaces"),
                    [("keep", tr("Keep spaces")), ("hyphen", tr("Use hyphens")), ("underscore", tr("Use underscores"))]).SetToolTip(
            tr("Replace spaces in saved filenames with hyphens or underscores if needed.")
        )
        self.choice(self.settings, "filename_case", tr("Letter case"),
                    [("original", tr("Keep original case")), ("lowercase", tr("Lowercase")), ("uppercase", tr("Uppercase"))]).SetToolTip(
            tr("Choose how the app capitalizes letters in saved filenames.")
        )
        self.check(self.settings, "ascii_names", tr("Use ASCII characters")).SetToolTip(
            tr("Use basic Latin characters in saved names for compatibility with more devices.")
        )
        self.choice(self.settings, "existing_files", tr("If a file is already saved"),
                    [("reuse", tr("Reuse completed files")), ("new", tr("Save another copy"))]).SetToolTip(
            tr("Reuse a saved file or create a new copy with a distinct name.")
        )

        self.button(tr("Template Preview…"), self.preview_files).SetToolTip(
            tr("Show an example path made from the current folder and filename options.")
        )

    def preview_files(self):
        example = {
            "title": "Demo Book", "authors": ["Example Author"], "asin": "B000000001",
            "subtitle": "A Memoir", "narrators": ["Example Narrator"], "series": "Example Series",
            "seriesNumber": "2", "publisher": "Example Press", "year": "2026", "language": "English",
        }
        try:
            layout = ArchiveLayout.from_settings(self.values_for(self.settings))
            paths = []
            for output in conversion_outputs(self.preview_conversion()):
                profile = ConversionOptions.read(output)
                chapter = (1, "The Beginning") if profile.chapter_mode == "separate" else ()
                paths.append(layout.destination(example, profile.format, *chapter, occupied=paths, preview=True))
            sample = "\n".join(map(str, paths))
        except (ValueError, OSError) as error:
            wx.MessageBox(str(error), tr("Template Preview"), wx.OK | wx.ICON_WARNING, self)
            return
        wx.MessageBox(tr("{0}\n\nTokens include {format}, {author}, {title}, {asin}, {series}, {narrator}, {chapterNumber}, and {chapter}.", sample), tr("Template Preview"), wx.OK, self)

    def jobs(self):
        self.heading(tr("Limits and progress"))
        self.number(self.settings, "download_limit", tr("Simultaneous downloads"), 1, 12).SetToolTip(
            tr("Limit the number of downloads that can run at once.")
        )
        self.number(self.settings, "conversion_limit", tr("Simultaneous conversions"), 1, 12).SetToolTip(
            tr("Limit the number of conversions that can run at once.")
        )
        bandwidth = self.number(
            self.settings, "bandwidth", tr("Bandwidth per download (kbps)"), 0, 1000000,
            accessible_label=tr("Bandwidth per download in kilobits per second, 0 for unlimited"),
        )
        bandwidth.SetToolTip(tr("Set the bandwidth in kilobits per second for each download. Enter 0 for unlimited."))
        preset_label = wx.StaticText(self, label=tr("Bandwidth preset"))
        presets = self.row(preset_label, wx.Choice(self, choices=[tr("Unlimited"), "128 kbps", "512 kbps", "1,024 kbps", "4,096 kbps", tr("Custom")]))
        presets.SetToolTip(tr("Choose a common speed limit or enter a bandwidth limit directly."))
        rates = [0, 128, 512, 1024, 4096]
        presets.SetSelection(rates.index(bandwidth.GetValue()) if bandwidth.GetValue() in rates else 5)
        def preset_changed(event):
            index = presets.GetSelection()
            if index < len(rates):
                bandwidth.SetValue(rates[index])
        presets.Bind(wx.EVT_CHOICE, preset_changed)
        self.number(
            self.settings, "timeout", tr("Request timeout (seconds)"), 0, 600,
            accessible_label=tr("Request timeout in seconds, 0 for unlimited"),
        ).SetToolTip(tr("Set the request timeout in seconds. Enter 0 to disable it."))
        self.note(tr("Enter 0 for unlimited bandwidth or timeout."))
        self.daily_download_limit()
        self.check(self.settings, "continue_after_error", tr("Continue after a job fails")).SetToolTip(
            tr("Start the jobs still waiting in the batch after one job fails.")
        )
        self.check(self.settings, "show_progress", tr("Show detailed transfer progress")).SetToolTip(
            tr("Show progress for each running job and for the batch.")
        )
        self.heading(tr("Log"))
        self.choice(self.settings, "log_level", tr("Log"),
                    [("off", tr("Off")), ("errors", tr("Errors only")), ("all", tr("Transfer results"))]).SetToolTip(
            tr("Choose whether the transfer log records failures, all results, or nothing.")
        )
        log = self.choose_path(self.settings, "log_file", tr("Log file"))
        log.SetToolTip(tr("Choose a file for logging transfer results."))
        self.button(tr("Use Default Location"), lambda: log.SetValue("")).SetToolTip(
            tr("Save the transfer log in DownAudible’s local application data folder.")
        )

    def daily_download_limit(self):
        daily = self.settings.get("daily_download_limit")
        if not isinstance(daily, dict):
            daily = {}
        limit = DownloadLimit.read(daily)
        self.heading(tr("Download pacing"))
        scope = self.choice(daily, "scope", tr("Daily download limit"), [
            ("off", tr("Off")), ("plus", tr("Audible Plus only")), ("all", tr("All titles")),
        ])
        amount = self.number(daily, "quantity", tr("Download limit"), 1, MAX_LIMIT)
        amount.SetValue(limit.quantity)
        unit = self.choice(daily, "unit", tr("Unit"), [("books", tr("Books")), ("mb", "MB"), ("gb", "GB")])
        if self.settings.get("daily_download_limit") is not daily:
            self.bindings.append((self.settings, "daily_download_limit", lambda: daily.copy()))
        scope.SetToolTip(tr("Limit new Audible audio over a rolling 24 hours."))
        self.note(tr("Downloads resume automatically as capacity becomes available."))

        def update_controls(_event=None):
            available = scope.GetSelection() > 0
            amount.Enable(available)
            unit.Enable(available)

        scope.Bind(wx.EVT_CHOICE, update_controls)
        update_controls()

    def notifications(self):
        self.heading(tr("Desktop Notifications") if LINUX else tr("Windows Notifications"))
        if not LINUX:
            self.button(tr("Open Notification Settings"), self.frame.open_notification_settings).SetToolTip(
                tr("Choose how Windows displays DownAudible notifications.")
            )
        self.button(tr("Send Test Notification"), lambda: self.frame.notify(tr("This is a test notification."))).SetToolTip(
            tr("Post a sample notification to check how it appears on this PC.")
        )
        self.heading(tr("Transfer Events"))
        data = self.settings["notifications"]
        self.feedback_items = {}
        for event, label in FEEDBACK_EVENTS.items():
            label = tr(label)
            entry = dict(data.get(event, {}))
            entry.setdefault("delivery", "off")
            entry.setdefault("sound", "softBell")
            entry.setdefault("custom_sound", self.settings.get("custom_sound", ""))
            self.feedback_items[event] = entry
            choices = DELIVERIES
            if event in {"bookFinished", "queueFinished"}:
                choices = [pair for pair in DELIVERIES if pair[0] in {"off", "soundOnly"}]
            self.choice(entry, "delivery", label, choices).SetToolTip(
                tr("Play a sound once per book when all its outputs are ready.") if event == "bookFinished"
                else tr("Choose how DownAudible reports {0}.", label.lower())
            )
            self.notification_sound(entry, label)

    def notification_sound(self, entry, label):
        sounds = [*self.frame.sounds().items(), ("system", tr("System default") if LINUX else tr("Windows default")), ("custom", tr("Custom Sound"))]
        custom_index = len(sounds) - 1
        choice = self.choice(entry, "sound", tr("{0} sound", label), sounds)
        choice.SetToolTip(tr("Choose a sound to hear a preview. Select Custom Sound to use an audio file."))
        choose = labeled(wx.Button(self, label=tr("Choose Audio…")), tr("Choose a sound for {0}", label))
        choice.GetContainingSizer().Add(choose, 0, wx.LEFT | wx.ALIGN_CENTER_VERTICAL, self.FromDIP(6))

        def show_path():
            path = entry["custom_sound"]
            name = entry.get("custom_sound_name") or (Path(path).name if path else "")
            choice.SetString(custom_index, tr("Custom Sound ({0})", name) if name else tr("Custom Sound"))
            choose.SetToolTip(tr("Selected sound: {0}", name) if name else tr("Choose an audio file for this transfer event."))

        def preview(event):
            choose.Show(choice.GetSelection() == custom_index)
            self.Layout()
            self.frame.play_sound(sounds[choice.GetSelection()][0], entry["custom_sound"])

        def browse(event):
            extensions = "*.wav;*.aif;*.aiff;*.m4a;*.mp3;*.aac;*.flac"
            with wx.FileDialog(self, tr("Choose Sound for {0}", label),
                               wildcard=tr("Audio files") + f" ({extensions})|{extensions}",
                               style=wx.FD_OPEN | wx.FD_FILE_MUST_EXIST) as dialog:
                if dialog.ShowModal() != wx.ID_OK:
                    return
                source = Path(dialog.GetPath())
            try:
                sound = import_notification_sound(source, self.frame.data_dir, ffmpeg=self.frame.tools.ffmpeg)
            except (OSError, ValueError) as error:
                wx.MessageBox(str(error), tr("Sound Could Not Be Imported"), wx.OK | wx.ICON_WARNING, self)
                return
            entry["custom_sound"] = str(sound)
            entry["custom_sound_name"] = source.name
            show_path()
            self.frame.play_sound("custom", entry["custom_sound"])

        show_path()
        choose.Show(choice.GetSelection() == custom_index)
        choice.Bind(wx.EVT_CHOICE, preview)
        choose.Bind(wx.EVT_BUTTON, browse)

    def apply(self, vault=None):
        super().apply()
        if self.title == "Library":
            purchase_date_options(self.settings["api"])
        elif self.title == "Downloads":
            if self.presets_changed:
                self.settings["download_presets"] = deepcopy(self.presets)
            if self.draft_conversion is not None:
                self.settings["conversion"] = deepcopy(self.draft_conversion)
            name = self.current_preset()
            if name:
                self.settings["default_download_preset"] = name
            else:
                self.settings.pop("default_download_preset", None)
        elif self.title in ("Conversion", "Preset"):
            profile = self.output_profile()
            validate_conversions(profile, require_upload=self.title == "Preset")
            self.settings["conversion"] = profile
        elif self.title == "Files" and not ArchiveLayout.from_settings(self.settings).is_valid:
            raise ValueError(tr("Check the folder and filename templates before saving."))
        elif self.title == "Notifications":
            for event, preferences in self.feedback_items.items():
                if (preferences["delivery"] in {"soundOnly", "both"} and preferences["sound"] == "custom"
                        and not preferences.get("custom_sound")):
                    raise ValueError(tr("Choose a custom audio file for {0} or select another sound.", tr(FEEDBACK_EVENTS[event])))
            self.settings["notifications"].update(self.feedback_items)
        elif self.title == "Audiobookshelf":
            self.shelf.save(vault)
            profile = self.settings["conversion"]
            index = self.upload.GetSelection()
            if index >= 0 and self.upload_ids[index] in [output_id(item) for item in conversion_outputs(profile)]:
                profile["upload_id"] = self.upload_ids[index]
            elif self.settings["audiobookshelf"].get("auto_upload"):
                raise ValueError(tr("Choose a replacement conversion to upload to Audiobookshelf."))


class PresetEditor(wx.Dialog):
    def __init__(self, parent, frame, name, preset, active):
        super().__init__(parent, title=tr("Edit Preset “{0}”", name), style=wx.DEFAULT_DIALOG_STYLE | wx.RESIZE_BORDER)
        self.draft = deepcopy(preset)
        box = wx.BoxSizer(wx.VERTICAL)
        if active:
            warning = wx.StaticText(self, label=tr("This is your default preset. Saving changes also updates future downloads."))
            warning.Wrap(self.FromDIP(405))
            box.Add(warning, 0, wx.EXPAND | wx.ALL, self.FromDIP(12))
        self.page = SettingsPage(self, frame, "Preset", settings=self.draft)
        box.Add(self.page, 1, wx.EXPAND)
        box.Add(self.CreateStdDialogButtonSizer(wx.OK | wx.CANCEL), 0, wx.EXPAND | wx.ALL, self.FromDIP(10))
        self.FindWindow(wx.ID_OK).SetLabel(tr("Save"))
        self.SetSizer(box)
        self.Bind(wx.EVT_BUTTON, self.save, id=wx.ID_OK)
        place_dialog(self, parent, (670, 690), (470, 360))

    def save(self, _event):
        try:
            self.page.apply()
            self.result = preset_values(self.draft["download"], self.draft["conversion"])
        except ValueError as error:
            wx.MessageBox(str(error), tr("Check Download Options"), wx.OK | wx.ICON_ERROR, self)
            return
        self.EndModal(wx.ID_OK)


class SettingsDialog(wx.Dialog):
    def __init__(self, frame, page=None):
        super().__init__(frame, title=tr("DownAudible Settings"),
                         style=wx.DEFAULT_DIALOG_STYLE | wx.RESIZE_BORDER)
        self.frame = frame
        self.notebook = wx.Notebook(self, style=wx.NB_MULTILINE)
        self.pages = [SettingsPage(self.notebook, frame, name, preview_conversion=self.conversion_values)
                      for name in PAGES]
        for name, settings in zip(PAGES, self.pages, strict=True):
            self.notebook.AddPage(settings, tr(name))
        self.pages[PAGES.index("Downloads")].set_conversion = self.set_conversion
        self.notebook.Bind(wx.EVT_NOTEBOOK_PAGE_CHANGED, self.update_download_conversion_format)
        if page in PAGES:
            self.notebook.SetSelection(PAGES.index(page))
        layout = wx.BoxSizer(wx.VERTICAL)
        layout.Add(self.notebook, 1, wx.EXPAND | wx.ALL, self.FromDIP(10))
        layout.Add(self.CreateStdDialogButtonSizer(wx.OK | wx.CANCEL), 0, wx.EXPAND | wx.ALL, self.FromDIP(10))
        self.SetSizer(layout)
        self.FindWindow(wx.ID_CANCEL).SetLabel(tr("Cancel"))
        self.Bind(wx.EVT_BUTTON, self.on_apply, id=wx.ID_OK)
        place_dialog(self, frame, (760, 610), (460, 320))

    def set_conversion(self, profile):
        self.pages[PAGES.index("Conversion")].load_profile(profile)
        self.pages[PAGES.index("Audiobookshelf")].update_uploads(profile)

    def read_upload(self):
        shelf = self.pages[PAGES.index("Audiobookshelf")]
        index = shelf.upload.GetSelection()
        if index >= 0:
            self.pages[PAGES.index("Conversion")].upload_id = shelf.upload_ids[index]

    def conversion_values(self):
        page = self.pages[PAGES.index("Conversion")]
        if isinstance(page, SettingsPage):
            return page.output_profile()
        return page.values_for(self.frame.settings["conversion"])

    def update_download_conversion_format(self, event):
        downloads = PAGES.index("Downloads")
        if event.GetOldSelection() == PAGES.index("Audiobookshelf"):
            self.read_upload()
        if event.GetSelection() == PAGES.index("Audiobookshelf"):
            self.pages[event.GetSelection()].update_uploads(self.conversion_values())
        if event.GetSelection() == downloads:
            page = self.pages[downloads]
            page.set_download_conversion_format(output_formats(self.conversion_values()))
            page.update_default_label()
        event.Skip()

    def on_apply(self, event):
        if self.notebook.GetSelection() == PAGES.index("Audiobookshelf"):
            self.read_upload()
        self.pages[PAGES.index("Audiobookshelf")].update_uploads(self.conversion_values())
        try:
            with ExitStack() as vault, save_settings_changes(self.frame):
                for index, page in enumerate(self.pages):
                    try:
                        if page.title == "Audiobookshelf":
                            page.apply(vault)
                        else:
                            page.apply()
                    except (OSError, ValueError):
                        self.notebook.SetSelection(index)
                        raise
            self.pages[PAGES.index("General")].save_language()
        except (OSError, ValueError) as error:
            wx.MessageBox(str(error), tr("Settings Could Not Be Saved"), wx.OK | wx.ICON_ERROR, self)
        else:
            self.EndModal(wx.ID_OK)


class SetupDialog(wx.Dialog):
    def __init__(self, frame, index=-1):
        super().__init__(frame, title=tr("Set Up DownAudible"),
                         style=wx.DEFAULT_DIALOG_STYLE | wx.RESIZE_BORDER)
        self.frame = frame
        self.index = index
        self.history = [-1] if index >= 0 else []
        self.panel = None
        self.heading = None
        self.layout = wx.BoxSizer(wx.VERTICAL)
        self.SetSizer(self.layout)
        self.Bind(wx.EVT_SIZE, self.resize_heading)
        self.Bind(wx.EVT_CHAR_HOOK, self.on_key)
        place_dialog(self, frame, (700, 520), (460, 300))
        self.configure()

    def configure(self):
        self.layout.Clear(delete_windows=True)
        if self.index in range(len(PAGES)):
            label = tr("{0}  (Step {1} of {2})", tr(PAGES[self.index]), self.index + 1, len(PAGES))
            body = self.panel = SettingsPage(self, self.frame, PAGES[self.index])
        else:
            label = tr("Welcome to DownAudible") if self.index < 0 else tr("You’re Ready to Go")
            self.panel = None
            message = (
                tr("Connect your Audible account, then choose where to save your books and how to download and convert them.\n\n"
                "You can adjust these choices at any time in Settings.")
                if self.index < 0 else tr("Open DownAudible, or read the guide from Help > DownAudible Help.")
            )
            # Only the interactive Setup pages need a panel in the tab order.
            body = wx.ScrolledCanvas(self, style=wx.VSCROLL | wx.BORDER_NONE)
            body.DisableFocusFromKeyboard()
            body.SetMinSize((1, 1))
            body.SetScrollRate(0, self.FromDIP(16))
            note = wx.StaticText(body, label=message)
            inset = self.FromDIP(8)
            text = wx.BoxSizer(wx.VERTICAL)
            text.Add(note, 0, wx.EXPAND | wx.ALL, inset)
            body.SetSizer(text)

            def resize_note(event):
                width = max(1, body.GetClientSize().width - 2 * inset)
                wrap_text(note, message, width)
                body.FitInside()
                event.Skip()

            body.Bind(wx.EVT_SIZE, resize_note)
        heading = wx.StaticText(self)
        self.heading = (heading, label)
        heading.SetFont(heading.GetFont().Scale(1.4).Bold())
        self.wrap_heading()
        self.layout.Add(heading, 0, wx.EXPAND | wx.ALL, self.FromDIP(16))
        self.layout.Add(body, 1, wx.EXPAND | wx.LEFT | wx.RIGHT, self.FromDIP(8))
        row = wx.WrapSizer(wx.HORIZONTAL, 0)
        gap = self.FromDIP(8)
        if self.index > -1:
            back = wx.Button(self, label=tr("Back"))
            back.Bind(wx.EVT_BUTTON, lambda event: self.move(-1))
            row.Add(back, 0, wx.BOTTOM, gap)
        row.AddStretchSpacer()
        secondary = wx.Button(self, label=tr("Skip Setup") if self.index == -1 else
                              tr("View DownAudible Help") if self.index == len(PAGES) else tr("Skip Configuration"))
        secondary.Bind(wx.EVT_BUTTON, lambda event: self.finish(help_requested=True)
                       if self.index == len(PAGES) else self.move(len(PAGES) - self.index))
        row.Add(secondary, 0, wx.RIGHT | wx.BOTTOM, gap)
        label = tr("Open DownAudible") if self.index == len(PAGES) else tr("Continue")
        if self.index == PAGES.index("Accounts") and not self.frame.library.signed_in:
            label = tr("Continue Without an Account")
        primary = wx.Button(self, label=label)
        primary.SetDefault()
        primary.Bind(wx.EVT_BUTTON, lambda event: self.finish() if self.index == len(PAGES) else self.move(1))
        row.Add(primary, 0, wx.BOTTOM, gap)
        self.layout.Add(row, 0, wx.EXPAND | wx.LEFT | wx.RIGHT | wx.TOP, self.FromDIP(14))
        self.layout.AddSpacer(self.FromDIP(6))
        self.Layout()
        primary.SetFocus()

    def resize_heading(self, event):
        self.wrap_heading()
        self.Layout()
        event.Skip()

    def on_key(self, event):
        if event.ControlDown() and event.ShiftDown() and not event.AltDown():
            key = event.GetKeyCode()
            if key == ord("B") and self.history:
                self.move(-1)
                return
            if key == ord("P") and self.index < len(PAGES):
                self.move(len(PAGES) - self.index)
                return
            if key == ord("M") and self.index == len(PAGES):
                self.finish(help_requested=True)
                return
        event.Skip()

    def wrap_heading(self):
        if self.heading is not None:
            label, message = self.heading
            width = max(self.FromDIP(32), self.GetClientSize().width - self.FromDIP(32))
            wrap_text(label, message, width)

    def move(self, step):
        try:
            with ExitStack() as vault, save_settings_changes(self.frame):
                if self.panel is not None:
                    if self.index == PAGES.index("Audiobookshelf"):
                        self.panel.apply(vault)
                    else:
                        self.panel.apply()
            if self.index == PAGES.index("General"):
                self.panel.save_language()
        except (OSError, ValueError) as error:
            wx.MessageBox(str(error), tr("Check Your Settings"), wx.OK | wx.ICON_WARNING, self)
            return
        if step < 0:
            self.index = self.history.pop()
        else:
            self.history.append(self.index)
            self.index += step
        self.configure()

    def finish(self, help_requested=False):
        try:
            with save_settings_changes(self.frame):
                self.frame.settings["setup_complete"] = True
        except (OSError, ValueError) as error:
            wx.MessageBox(str(error), tr("Setup Could Not Be Saved"), wx.OK | wx.ICON_WARNING, self)
        else:
            self.EndModal(wx.ID_HELP if help_requested else wx.ID_OK)
