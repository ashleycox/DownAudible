"""Download options and the Downloads workspace."""

from copy import deepcopy
from datetime import datetime
from functools import partial
from pathlib import Path

import wx

from .localization import tr
from .desktop import FILE_MANAGER, SEPARATOR
from .archive import ArchiveError, ArchiveLayout
from .download_presets import matching_preset, validate_conversions
from .preset_views import PresetActions, restore_download_defaults_dialog
from .media import AUDIO_FORMATS, valid_activation_bytes
from .queue import RETRYABLE, accepts_activation_bytes, same_download_folder
from .report_list import report_list
from .settings_views import DOWNLOAD_CHOICES, Form, PresetEditor, SettingsPage, labeled, place_dialog, save_settings_changes
from .workspace_layout import WorkspacePanel
from .state import DEFAULT_CONVERSION, DEFAULT_DOWNLOAD, OPEN_AFTER_SAVING, native_folder_template, conversion_outputs, output_formats, output_labels, output_id


OUTPUT_FORMATS = (("m4b", "M4B"), ("m4a", "M4A"), ("mp3", "MP3"))
CHAPTER_MODES = (("single", tr("One file")), ("separate", tr("Separate chapter files")))


def retry_folder_dialog(parent, current, folders):
    dialog = wx.Dialog(parent, title=tr("Where should DownAudible save these downloads?"),
                       style=wx.DEFAULT_DIALOG_STYLE | wx.RESIZE_BORDER)
    margin = dialog.FromDIP(12)
    layout = wx.BoxSizer(wx.VERTICAL)
    for label, paths in ((tr("Current folder"), [current]), (tr("Saved for these downloads"), folders)):
        layout.Add(wx.StaticText(dialog, label=label), 0, wx.TOP | wx.LEFT, margin)
        style = wx.TE_READONLY | (wx.TE_MULTILINE if len(paths) > 1 else 0)
        field = wx.TextCtrl(dialog, value="\n".join(paths), style=style, name=label)
        layout.Add(field, int(len(paths) > 1), wx.EXPAND | wx.LEFT | wx.RIGHT, margin)
    detail = wx.StaticText(dialog, label=tr("Switching folders leaves the original partial audio in place and "
                           "resumes any partial audio in the current folder."))
    detail.Wrap(dialog.FromDIP(460))
    layout.Add(detail, 0, wx.EXPAND | wx.ALL, margin)
    actions = dialog.CreateStdDialogButtonSizer(wx.YES_NO | wx.CANCEL)
    current_button = dialog.FindWindow(wx.ID_YES)
    current_button.SetLabel(tr("Use Current Folder"))
    dialog.FindWindow(wx.ID_NO).SetLabel(tr("Use Original Folder") if len(folders) == 1 else tr("Use Original Folders"))
    dialog.SetEscapeId(wx.ID_CANCEL)
    dialog.SetAffirmativeId(wx.ID_YES)
    dialog.Bind(wx.EVT_BUTTON, lambda event: dialog.EndModal(wx.ID_NO), id=wx.ID_NO)
    layout.Add(actions, 0, wx.EXPAND | wx.LEFT | wx.RIGHT | wx.BOTTOM, margin)
    dialog.SetSizerAndFit(layout)
    dialog.CentreOnParent()
    current_button.SetDefault()
    current_button.SetFocus()
    return dialog


def selected_rows(control):
    row = control.GetFirstSelected()
    while row >= 0:
        yield row
        row = control.GetNextSelected(row)


def available_outputs(jobs, *, player=False):
    paths = {}
    for job in jobs:
        for value in job["files"]:
            path = Path(value)
            if not path.is_file() or (player and path.suffix.lstrip(".").casefold() not in AUDIO_FORMATS):
                continue
            paths[path] = None
            if player:
                break
    return list(paths)


def download_example_paths(settings, book, options, source_format=None):
    layout = ArchiveLayout.from_settings({**settings, "folder_template": options["folder_template"]},
                                         options["destination"])
    if not layout.is_valid:
        raise ArchiveError(tr("Check the folder and filename templates."))
    conversion = options.get("conversion", settings["conversion"])
    requested_format = "aaxc" if settings["api"]["format"] == "aaxcOnly" else "aax"
    paths = []
    if options["downloadAudio"]:
        original_format = source_format or requested_format
        if not options["convert"] or options["keepOriginal"]:
            if layout.keep_aax_filename and original_format == "aax" and source_format is None:
                paths.append(str(layout.directory(book, original_format)))
                paths.append(tr("Uses Audible’s AAX filename when available."))
            else:
                paths.append(str(layout.destination(book, original_format)))
        if options["convert"]:
            for output in conversion_outputs(conversion):
                chapter = (1, "First Chapter") if output["chapter_mode"] == "separate" else ()
                paths.append(str(layout.destination(book, output["format"], *chapter, occupied=list(map(Path, paths)))))
    elif any(options[key] for key in ("downloadPDF", "downloadCover", "downloadChapters", "downloadAnnotations")):
        paths.append(str(layout.directory(book, source_format or "extras")))
    return paths


class DownloadDialog(wx.Dialog, PresetActions):
    def __init__(self, frame, books, options=None, title=tr("Download As")):
        super().__init__(frame, title=title, style=wx.DEFAULT_DIALOG_STYLE | wx.RESIZE_BORDER)
        self.frame = frame
        self.settings = frame.settings
        self.books = books
        self.options = dict(deepcopy(frame.settings["download"]), **(options or {}))
        self.conversion = dict(deepcopy(frame.settings["conversion"]))
        self.options["conversion"] = self.conversion
        self.options.setdefault("destination", frame.settings["archive_root"])
        self.options.setdefault("folder_template", frame.settings["folder_template"])
        self.restart = self.options.get("restart", False)
        if self.restart:
            self.options["downloadAudio"] = True
        self.form = Form(self)
        name = books[0]["title"] if len(books) == 1 else tr("{0} selected books", len(books))
        self.form.heading(name)
        if self.restart:
            self.form.note(tr("Restart discards saved partial audio and downloads the selected books from the beginning."))
        self.add_preset_actions(self.form, PresetEditor, batch=True)
        checks = {}
        for key, label in DOWNLOAD_CHOICES:
            checks[key] = self.form.check(self.options, key, label)
            checks[key].Bind(wx.EVT_CHECKBOX, self._update_preview)
        self.checks = checks
        self.download_audio = checks["downloadAudio"]
        self.convert = checks["convert"]
        self.keep_original = checks["keepOriginal"]
        self.download_audio.Enable(not self.restart)
        self.output_format = self.form.choice(self.conversion, "format", tr("Output format"), OUTPUT_FORMATS)
        self.chapters = self.form.choice(self.conversion, "chapter_mode", tr("Chapters"), CHAPTER_MODES)
        self.outputs = self.form.row(wx.StaticText(self.form, label=tr("Conversions")),
                                     wx.TextCtrl(self.form, style=wx.TE_MULTILINE | wx.TE_READONLY,
                                                 size=(-1, self.FromDIP(55))))
        self.edit_conversions = self.form.button(tr("Conversion Options…"), self.conversion_options)
        self.upload_label = wx.StaticText(self.form, label=tr("Conversion to upload"))
        self.upload = self.form.row(self.upload_label, wx.Choice(self.form))
        self.upload.Bind(wx.EVT_CHOICE, self.choose_upload)
        for control in (self.output_format, self.chapters):
            control.Bind(wx.EVT_CHOICE, self._update_preview)
        self.form.note(tr("These options apply to this batch. Use as download defaults saves them for future downloads."))
        if self.restart:
            destination = wx.TextCtrl(self.form, value=self.options["destination"], style=wx.TE_READONLY)
            self.form.row(wx.StaticText(self.form, label=tr("Save to")), destination)
        else:
            destination = self.form.choose_path(self.options, "destination", tr("Save to"), folder=True)
            self.destination = destination
            destination.Bind(wx.EVT_TEXT, self._update_preview)
        template = self.form.text(self.options, "folder_template", tr("Folder template"),
                                  value=native_folder_template(self.options["folder_template"]),
                                  getter=native_folder_template)
        self.template = template
        template.Bind(wx.EVT_TEXT, self._update_preview)
        self.form.note(tr("Use fields such as {format}, {author}, {title}, and {asin}. Separate folders with a {0}.", tr(SEPARATOR)))
        self.open_after_saving = self.form.choice(self.options, "open_after_saving", tr("Open after saving"), [(key, tr(text)) for key, text in OPEN_AFTER_SAVING])
        self.form.heading(tr("Example paths"))
        self.preview = labeled(wx.TextCtrl(self.form, style=wx.TE_MULTILINE | wx.TE_READONLY,
                                           size=(-1, self.FromDIP(80))), tr("Example paths"))
        self.form.add_row(self.preview, wx.EXPAND)
        self.form.complete()
        layout = wx.BoxSizer(wx.VERTICAL)
        layout.Add(self.form, 1, wx.EXPAND | wx.ALL, self.FromDIP(6))
        self.remember = wx.CheckBox(self, label=tr("Use as download defaults"))
        self.remember.SetToolTip(tr("Save these options and destination for future downloads."))
        footer = wx.WrapSizer(wx.HORIZONTAL, wx.REMOVE_LEADING_SPACES)
        footer.Add(self.remember, 0, wx.ALIGN_CENTER_VERTICAL | wx.RIGHT, self.FromDIP(10))
        footer.AddStretchSpacer()
        buttons = self.CreateStdDialogButtonSizer(wx.OK | wx.CANCEL)
        self.primary = self.FindWindow(wx.ID_OK)
        self.primary.SetLabel(tr("Restart") if self.restart else tr("Download"))
        self.primary.SetDefault()
        footer.Add(buttons, 0, wx.ALIGN_CENTER_VERTICAL)
        layout.Add(footer, 0, wx.EXPAND | wx.ALL, self.FromDIP(10))
        self.SetSizer(layout)
        place_dialog(self, frame, preferred=(700, 660), minimum=(470, 370))
        self.remember.Bind(wx.EVT_CHECKBOX, self._update_preview)
        self.Bind(wx.EVT_BUTTON, self._apply, id=wx.ID_OK)
        self._update_preview()

    def choose_upload(self, event):
        self.conversion["upload_id"] = output_id(conversion_outputs(self.conversion)[event.GetSelection()])
        self._update_preview()

    def current_values(self):
        self.form.apply()
        return self.options, self.conversion

    def reset_batch(self):
        self.remember.SetValue(False)
        if not self.restart:
            self.destination.ChangeValue(self.settings["archive_root"])
        self.template.ChangeValue(native_folder_template(self.settings["folder_template"]))
        self.apply_audio_options(self.settings["download"], self.settings["conversion"])

    def apply_audio_options(self, options, conversion):
        for key, control in self.checks.items():
            control.SetValue(bool(options[key]) or (key == "downloadAudio" and self.restart))
        self.conversion.clear()
        self.conversion.update(deepcopy(conversion))
        self.output_format.SetStringSelection(conversion["format"].upper())
        self.chapters.SetSelection(next(index for index, (mode, _) in enumerate(CHAPTER_MODES)
                                        if mode == conversion["chapter_mode"]))
        after = {key: tr(text) for key, text in OPEN_AFTER_SAVING}
        self.open_after_saving.SetStringSelection(after.get(options["open_after_saving"], after["off"]))
        self._update_preview()

    def conversion_options(self):
        self.form.apply()
        settings = {"conversion": deepcopy(self.conversion)}
        with wx.Dialog(self, title=tr("Conversion Options"), style=wx.DEFAULT_DIALOG_STYLE | wx.RESIZE_BORDER) as dialog:
            box = wx.BoxSizer(wx.VERTICAL)
            page = SettingsPage(dialog, self.frame, "Conversion", settings=settings)
            box.Add(page, 1, wx.EXPAND)
            box.Add(dialog.CreateStdDialogButtonSizer(wx.OK | wx.CANCEL), 0, wx.EXPAND | wx.ALL, self.FromDIP(10))
            dialog.SetSizer(box)
            dialog.SetSize(self.FromDIP((620, 560)))
            dialog.CentreOnParent()
            while dialog.ShowModal() == wx.ID_OK:
                try:
                    page.apply()
                except ValueError as error:
                    wx.MessageBox(str(error), tr("Conversion Options"), wx.OK | wx.ICON_ERROR, self)
                    continue
                self.apply_audio_options(self.options, settings["conversion"])
                break

    def restore_defaults(self, _event=None):
        with restore_download_defaults_dialog(self) as dialog:
            if dialog.ShowModal() != wx.ID_OK:
                return
        try:
            with save_settings_changes(self.frame):
                self.settings["download"].update(DEFAULT_DOWNLOAD)
                self.settings["conversion"].clear()
                self.settings["conversion"].update(DEFAULT_CONVERSION)
                self.settings.pop("default_download_preset", None)
        except (OSError, ValueError) as error:
            wx.MessageBox(str(error), tr("Download Defaults Could Not Be Restored"), wx.OK | wx.ICON_ERROR, self)
            return
        self.preset_name = None
        self.apply_audio_options(DEFAULT_DOWNLOAD, DEFAULT_CONVERSION)

    def write_presets(self, presets, *, changed=None, renamed=None):
        applied = changed and self.current_preset() == changed
        active = matching_preset(self.settings.get("default_download_preset"), self.presets,
                                 self.settings["download"], self.settings["conversion"])
        try:
            with save_settings_changes(self.frame):
                self.settings["download_presets"] = presets
                if changed and active == changed:
                    if renamed:
                        self.settings.update(deepcopy(presets[renamed]), default_download_preset=renamed)
                    else:
                        self.settings.pop("default_download_preset", None)
        except (OSError, ValueError) as error:
            wx.MessageBox(str(error), tr("Download Presets Could Not Be Saved"), wx.OK | wx.ICON_ERROR, self)
        else:
            self.presets = presets
            if applied:
                self.preset_name = renamed
                if renamed:
                    self.apply_preset(renamed)
            return True

    def _preview_text(self):
        if not self.options["destination"].strip():
            raise ValueError(tr("Choose where to save the files."))
        if self.options["downloadAudio"] and self.options["convert"]:
            validate_conversions(self.conversion, require_upload=self.settings["audiobookshelf"].get("auto_upload"))
        if self.remember.IsChecked():
            validate_conversions(self.conversion, require_upload=True)
        eligible = self.frame.downloadable_books(self.books, audio=self.options["downloadAudio"])
        if not eligible:
            raise ValueError(tr("All selected titles are ignored for audio downloads."))
        files = [] if self.restart else self.frame.files_for_book(eligible[0])
        source = next((path.suffix.lstrip(".").casefold() for path in files if path.is_file()), None)
        paths = download_example_paths(self.settings, eligible[0], self.options, source)
        if not paths:
            raise ValueError(tr("Choose audio or at least one companion file."))
        skipped = len(self.books) - len(eligible)
        if skipped:
            paths.insert(0, tr("One ignored title will be skipped.") if skipped == 1 else tr("{0} ignored titles will be skipped.", skipped))
        return "\n".join(paths)

    def _update_preview(self, event=None):
        self.form.apply()
        outputs = conversion_outputs(self.conversion)
        ids = [output_id(item) for item in outputs]
        picked = self.conversion.get("upload_id", ids[0])
        labels = output_labels(self.conversion)
        self.outputs.ChangeValue("\n".join(labels))
        self.form.show_field(self.outputs, len(outputs) > 1)
        for control in (self.output_format, self.chapters):
            self.form.show_field(control, len(outputs) == 1)
        self.upload.Set(labels)
        self.upload.SetSelection(ids.index(picked) if picked in ids else wx.NOT_FOUND)
        self.form.show_field(self.upload, len(outputs) > 1 or picked not in ids)
        label = tr("Convert to {0}", output_formats(self.conversion))
        if self.convert.GetLabel() != label:
            self.convert.SetLabel(label)
            labeled(self.convert, label)
        self.convert.Enable(self.options["downloadAudio"])
        converting = self.options["downloadAudio"] and self.options["convert"]
        self.edit_conversions.Enable(converting or self.remember.IsChecked())
        for control in (self.keep_original, self.output_format, self.chapters):
            control.Enable(converting)
        self.form.Layout()
        self.form.FitInside()
        try:
            text = self._preview_text()
        except (OSError, ValueError) as error:
            self.preview.ChangeValue(str(error))
            self.primary.Disable()
        else:
            self.preview.ChangeValue(text)
            self.primary.Enable()

    def _apply(self, event):
        self.form.apply()
        try:
            self._preview_text()
        except (OSError, ValueError) as error:
            wx.MessageBox(str(error), tr("Check Download Options"), wx.OK | wx.ICON_ERROR, self)
        else:
            self.options["default_download_preset"] = self.current_preset()
            self.EndModal(wx.ID_OK)


class TransfersPanel(WorkspacePanel):
    def __init__(self, parent, frame):
        super().__init__(parent)
        self.frame = frame
        self.batches = []
        self.rows = []
        self.active_batch = None
        self.layout = wx.BoxSizer(wx.VERTICAL)

        title = wx.StaticText(self, label=tr("Downloads"))
        title.SetFont(title.GetFont().Scale(1.4).Bold())
        margin = self.FromDIP(12)
        gap = self.FromDIP(8)
        self.layout.Add(title, 0, wx.LEFT | wx.TOP, margin)

        toolbar = wx.WrapSizer(wx.HORIZONTAL, wx.REMOVE_LEADING_SPACES)
        batch = wx.BoxSizer(wx.HORIZONTAL)
        batch.Add(wx.StaticText(self, label=tr("Show")), 0, wx.ALIGN_CENTER_VERTICAL | wx.RIGHT, gap)
        self.show = wx.Choice(self)
        self.show.SetName(tr("Show batch"))
        self.show.Bind(wx.EVT_CHOICE, self._batch_selected)
        batch.Add(self.show, 1, wx.ALIGN_CENTER_VERTICAL)
        toolbar.Add(batch, 1, wx.ALIGN_CENTER_VERTICAL | wx.RIGHT | wx.BOTTOM, gap)
        self.actions = wx.Button(self, label=tr("Download &Actions"))
        self.actions.Bind(wx.EVT_BUTTON, lambda event: self.show_actions())
        toolbar.Add(self.actions, 0, wx.ALIGN_CENTER_VERTICAL | wx.RIGHT | wx.BOTTOM, gap)
        self.cancel_button = self._button(toolbar, tr("Cancel Batch"), lambda: self.frame.queue.cancel())
        self.retry_button = self._button(toolbar, tr("Retry Incomplete"), lambda: self.retry())
        self.show.SetToolTip(tr("Choose the current transfer batch or an earlier batch."))
        self.actions.SetToolTip(tr("Open commands for the selected transfers and saved files."))
        self.cancel_button.SetToolTip(tr("Stop the current batch and keep its saved progress for a retry."))
        self.retry_button.SetToolTip(tr("Retry failed or interrupted jobs in the displayed batch."))
        self.layout.Add(toolbar, 0, wx.EXPAND | wx.LEFT | wx.RIGHT | wx.TOP, margin)
        self.layout.AddSpacer(self.FromDIP(4))

        self.list = report_list(self, tr("Transfers"), (
            (tr("Title"), 165), (tr("Job"), 85), (tr("Status"), 105), (tr("Progress"), 80), (tr("Details"), 215),
        ), fill=4, style=wx.LC_HRULES)
        self.list.SetMinSize(self.FromDIP((100, 100)))
        self.list.Bind(wx.EVT_LIST_ITEM_RIGHT_CLICK, self._right_click)
        self.list.Bind(wx.EVT_CONTEXT_MENU, self._keyboard_context)
        self.list.Bind(wx.EVT_LIST_ITEM_ACTIVATED, lambda event: self.reveal())
        self.list.Bind(wx.EVT_KEY_DOWN, self._key)
        self.layout.Add(self.list, 1, wx.EXPAND | wx.LEFT | wx.RIGHT, margin)
        self.gauge = wx.Gauge(self, range=100)
        self.gauge.SetName(tr("Batch progress"))
        self.layout.Add(self.gauge, 0, wx.EXPAND | wx.TOP | wx.LEFT | wx.RIGHT, margin)
        self.summary = wx.StaticText(self, label=tr("No transfers yet."))
        self.layout.Add(self.summary, 0, wx.ALL, margin)
        self.set_content(self.layout)

    def _button(self, toolbar, label, callback):
        button = wx.Button(self, label=label)
        button.Bind(wx.EVT_BUTTON, lambda event: self.frame.guard(callback))
        toolbar.Add(button, 0, wx.ALIGN_CENTER_VERTICAL | wx.RIGHT | wx.BOTTOM, self.FromDIP(8))
        return button

    def refresh(self, state=None):
        state = state or self.frame.queue.snapshot()
        self.batches = [state["current"], *state["history"]]
        labels = [tr("Current Batch")]
        for batch in state["history"]:
            date = datetime.fromisoformat(batch["date"]).astimezone()
            labels.append(tr("{0} · {1} jobs", f'{date:%d %b %Y, %H:%M}', len(batch['jobs'])))
        if list(self.show.GetStrings()) != labels:
            self.show.Set(labels)
        selection = next((index for index, batch in enumerate(self.batches)
                          if batch and batch["id"] == self.active_batch), 0)
        self.show.SetSelection(selection)
        self._display(self.batches[selection])

    def _batch_selected(self, event):
        index = self.show.GetSelection()
        batch = self.batches[index]
        self.active_batch = batch["id"] if batch and index else None
        self._display(batch)
        self.frame.refresh_transfer_menu()

    def _display(self, batch):
        jobs = batch["jobs"] if batch else []
        old_ids = [job["id"] for job in self.rows]
        ids = [job["id"] for job in jobs]
        if old_ids != ids:
            selected = {job["id"] for job in self.selected()}
            self.list.DeleteAllItems()
            for index, job in enumerate(jobs):
                self.list.InsertItem(index, job["title"])
                if job["id"] in selected:
                    self.list.Select(index)
        self.rows = jobs
        show_progress = self.frame.settings["show_progress"]
        for index, job in enumerate(jobs):
            progress = job.get("progress")
            columns = (tr(job["kind"]), tr(job["status"]), f"{round(progress * 100)}%" if progress is not None and show_progress else "",
                       tr(job["detail"]))
            for column, value in enumerate(columns, 1):
                if self.list.GetItemText(index, column) != value:
                    self.list.SetItem(index, column, value)
        finished = sum(job["status"] not in {"Running", "Waiting"} for job in jobs)
        active = sum((job.get("progress") or 0) for job in jobs if job["status"] == "Running")
        self.gauge.SetValue(round((finished + active) * 100 / len(jobs)) if jobs else 0)
        self.gauge.Show(bool(jobs) and show_progress)
        text = tr("{0} of {1} jobs finished", finished, len(jobs)) if jobs else tr("No transfers yet.")
        if jobs and batch.get("date") and finished < len(jobs):
            from datetime import datetime, timezone
            elapsed = (datetime.now(timezone.utc) - datetime.fromisoformat(batch["date"]).astimezone()).total_seconds()
            if finished + active > 0 and elapsed > 2:
                seconds = max(0, int(elapsed * (len(jobs) / (finished + active) - 1)))
                text += tr(" · About {0}m {1}s left", seconds // 60, seconds % 60)
            from .state import conversion_outputs, output_id
            source = output_size = 0
            for job in jobs:
                options = job.get("options", {})
                if job["status"] not in ("Running", "Waiting") or not options.get("downloadAudio"):
                    continue
                duration = (job.get("book") or {}).get("durationSeconds") or 0
                if not job.get("matched_sources"):
                    source += duration * 96
                    if not options.get("convert") or options.get("keepOriginal"):
                        output_size += duration * 96
                if options.get("convert"):
                    output_size += duration * sum(o.get("bitrate") or 96 for o in conversion_outputs(batch["settings"]["conversion"])
                                                  if not job.get("required_outputs") or output_id(o) in job["required_outputs"])
            if source:
                text += tr(" · ~{0} MB source", f'{source / 8000:.0f}')
            if output_size:
                text += tr(" · ~{0} MB output", f'{output_size / 8000:.0f}')
        self.summary.SetLabel(text)
        config = self.frame.settings.get("background", {})
        if jobs and self.show.GetSelection() == 0 and config.get("speak") and finished < len(jobs):
            from time import monotonic
            from .background import speak
            if monotonic() >= getattr(self, "_next_announcement", 0):
                self._next_announcement = monotonic() + max(15, config.get("spoken", 30))
                speak(text.split(" · ")[0] + f". {int((finished + active) * 100 / len(jobs))} percent.")
        viewing_current = self.show.GetSelection() == 0
        self.cancel_button.Enable(viewing_current and any(job["status"] in {"Running", "Waiting"} for job in jobs))
        self.retry_button.Enable(not self.frame.queue.pending and any(job["status"] in RETRYABLE for job in jobs))
        self.Layout()

    def selected(self):
        return [self.rows[row] for row in selected_rows(self.list) if row < len(self.rows)]

    def shown_batch(self):
        index = self.show.GetSelection()
        return self.batches[index] if 0 <= index < len(self.batches) else None

    def can_restart(self, job, batch):
        return (job["status"] in RETRYABLE and job["kind"] == "Download"
                and self.frame.runner.has_partial(job, batch["settings"]))

    def _right_click(self, event):
        index = event.GetIndex()
        if index >= 0 and not self.list.IsSelected(index):
            for row in list(selected_rows(self.list)):
                self.list.Select(row, False)
            self.list.Select(index)
            self.list.Focus(index)
        self.show_actions()

    def _keyboard_context(self, event):
        if event.GetPosition() == wx.DefaultPosition:
            self.show_actions()
        else:
            event.Skip()

    def populate_actions(self, menu, *, shortcut_labels=True):
        selected = self.selected()
        current = self.show.GetSelection() == 0
        active = self.frame.queue.pending
        batch = self.shown_batch()

        def action(label, run, enabled=True):
            if not shortcut_labels:
                label = label.partition("\t")[0]
            item = menu.Append(wx.ID_ANY, label)
            item.Enable(bool(enabled))
            menu.Bind(wx.EVT_MENU, lambda event: self.frame.guard(run), item)

        action(tr("Cancel Selected Transfers"), self.cancel_selected,
               current and any(job["status"] in {"Running", "Waiting"} for job in selected))
        action(tr("Retry Selected Transfers") + "\tCtrl+Shift+R", lambda: self.retry(selected=True),
               not active and any(job["status"] in RETRYABLE for job in selected))
        action(tr("Retry with Activation Bytes…"), self.retry_with_activation,
               not active and any(self.can_retry_with_activation(job) for job in selected))
        action(tr("Restart Selected Downloads…") + "\tCtrl+Shift+T", lambda: self.retry(selected=True, restart=True),
               not active and batch and any(self.can_restart(job, batch) for job in selected))
        action(tr("Restart Incomplete Downloads…"), lambda: self.retry(restart=True),
               not active and batch and any(self.can_restart(job, batch) for job in self.rows))
        menu.AppendSeparator()
        action(tr("Show Output in {0}", tr(FILE_MANAGER)) + "\tCtrl+Shift+F", self.reveal, available_outputs(selected))
        action(tr("Open in Player"), self.open_audio, available_outputs(selected, player=True))
        action(tr("Show Partial Files") + "\tCtrl+Shift+P", self.reveal_partial,
               batch and any(self.frame.runner.has_partial(job, batch["settings"]) for job in selected))
        action(tr("Copy Errors") + "\tCtrl+Shift+E", self.copy_errors, any(job["status"] in {"Failed", "Warning"} for job in selected))
        menu.AppendSeparator()
        action(tr("Clear Completed"), self.clear_completed, not active and any(job["status"] == "Completed" for job in self.rows))
        action(tr("Remove from List") + "\tDelete", self.remove_selected, not active and selected)

    def show_actions(self):
        menu = wx.Menu()
        self.populate_actions(menu)
        self.PopupMenu(menu)
        menu.Destroy()

    def _key(self, event):
        if event.GetKeyCode() in (wx.WXK_DELETE, wx.WXK_BACK):
            if not self.frame.queue.pending:
                self.frame.guard(self.remove_selected)
        elif event.ControlDown() and event.ShiftDown() and not event.AltDown():
            handlers = {
                ord("R"): lambda: self.retry(selected=True),
                ord("T"): lambda: self.retry(selected=True, restart=True),
                ord("F"): self.reveal, ord("P"): self.reveal_partial, ord("E"): self.copy_errors,
            }
            handler = handlers.get(event.GetKeyCode())
            if handler:
                self.frame.guard(handler)
            else:
                event.Skip()
        else:
            event.Skip()

    def cancel_selected(self):
        identifiers = {job["id"] for job in self.selected()}
        if identifiers:
            self.frame.queue.cancel(identifiers)

    def remove_selected(self):
        identifiers = {job["id"] for job in self.selected()}
        batch = self.shown_batch()
        if identifiers and batch:
            self.frame.queue.remove(identifiers, batch_id=batch["id"])

    def clear_completed(self):
        if batch := self.shown_batch():
            self.frame.queue.remove(completed_only=True, batch_id=batch["id"])

    @staticmethod
    def can_retry_with_activation(job):
        return job["status"] in RETRYABLE and accepts_activation_bytes(job)

    def activation_dialog(self):
        message = (tr("Enter the eight hexadecimal activation characters for the selected AAX audio.\n"
                   "Leave blank to use the Audible account saved with each job."))
        return wx.PasswordEntryDialog(self, message, tr("Retry with Activation Bytes"))

    def retry_with_activation(self):
        batch = self.shown_batch()
        identifiers = {job["id"] for job in self.selected() if self.can_retry_with_activation(job)}
        if not batch or not identifiers:
            return
        with self.activation_dialog() as dialog:
            while dialog.ShowModal() == wx.ID_OK:
                value = dialog.GetValue().strip()
                if not value or valid_activation_bytes(value):
                    prepare_activation = partial(self.frame.runner.retry_activation_reference, value)
                    break
                self.frame.error(tr("Enter eight hexadecimal activation characters or leave the field blank."),
                                 tr("Check the Activation Bytes"))
            else:
                return
        self.retry_batch(batch["id"], identifiers, prepare_activation=prepare_activation)

    def retry(self, *, selected=False, restart=False):
        batch = self.shown_batch()
        if batch is None:
            return
        jobs = self.selected() if selected else batch["jobs"]
        identifiers = {job["id"] for job in jobs if job["status"] in RETRYABLE}
        if not identifiers:
            return
        current = self.frame.settings["archive_root"]
        saved = self.frame.queue.retry_folders(batch["id"], identifiers, restart=restart)
        folders = list(dict.fromkeys(folder for folder in saved.values() if folder))
        if restart and not folders:
            self.frame.set_status(tr("No partial audio is available to restart in this batch."))
            return
        destination = None
        different = [folder for folder in folders if not same_download_folder(folder, current)]
        if different:
            with retry_folder_dialog(self, current, folders) as dialog:
                answer = dialog.ShowModal()
            if answer == wx.ID_YES:
                destination = current
            elif answer != wx.ID_NO:
                return
        if restart and (not destination or len(different) < len(folders)):
            message = (tr("Restart the downloads staying in their original folder? This removes their partial audio.\n\n")
                       + "\n".join([current] if destination else folders))
            with wx.MessageDialog(self, message, tr("Restart Incomplete Downloads"),
                                  wx.YES_NO | wx.NO_DEFAULT | wx.ICON_QUESTION) as dialog:
                if dialog.ShowModal() != wx.ID_YES:
                    return
        if current != self.frame.settings["archive_root"]:
            self.frame.set_status(tr("The download folder changed. Review the batch and try again."))
            return
        self.retry_batch(batch["id"], identifiers, restart=restart, destination=destination, expected_folders=saved)

    def retry_batch(self, batch_id, identifiers, **options):
        try:
            started = self.frame.queue.retry(batch_id, identifiers, **options)
        except (OSError, ValueError, RuntimeError) as error:
            self.frame.error(str(error), tr("Could Not Retry Transfers"))
            return
        if started:
            self.active_batch = None
            self.refresh()

    def reveal(self):
        paths = available_outputs(self.selected())
        if not paths:
            self.frame.set_status(tr("No saved files are available for the selected jobs."))
        for path in paths:
            self.frame.show_file(path)

    def open_audio(self):
        for path in available_outputs(self.selected(), player=True):
            self.frame.open_file(path)

    def reveal_partial(self):
        batch = self.shown_batch()
        if not batch:
            return
        settings = batch["settings"]
        folders = dict.fromkeys(self.frame.runner.stage_for(job, settings).path
                                for job in self.selected() if self.frame.runner.has_partial(job, settings))
        if not folders:
            self.frame.set_status(tr("No partial files are available for the selected jobs."))
        for folder in folders:
            self.frame.open_file(folder)

    def copy_errors(self):
        text = "\n".join(f"{job['title']}: {job['detail']}" for job in self.selected() if job["status"] in {"Failed", "Warning"})
        if text and wx.TheClipboard.Open():
            try:
                wx.TheClipboard.SetData(wx.TextDataObject(text))
            finally:
                wx.TheClipboard.Close()
