"""Download options and the Downloads workspace."""

from copy import deepcopy
from datetime import datetime
from functools import partial
from pathlib import Path

import wx

from .archive import ArchiveError, ArchiveLayout
from .download_presets import BUILT_IN_PRESETS, available_name, built_in_settings, stored_presets
from .media import AUDIO_FORMATS, ConversionOptions, valid_activation_bytes
from .queue import RETRYABLE, accepts_activation_bytes
from .report_list import report_list
from .settings_views import DOWNLOAD_CHOICES, Form, SettingsPage, labeled, place_dialog, save_settings_changes
from .workspace_layout import WorkspacePanel
from .state import DEFAULT_CONVERSION, DEFAULT_DOWNLOAD, OPEN_AFTER_SAVING, native_folder_template, conversion_outputs, output_formats, output_labels, output_id


OUTPUT_FORMATS = (("m4b", "M4B"), ("m4a", "M4A"), ("mp3", "MP3"))
CHAPTER_MODES = (("single", "One file"), ("separate", "Separate chapter files"))


def restore_download_defaults_dialog(parent):
    dialog = wx.Dialog(parent, title="Restore Download Defaults?")
    margin = dialog.FromDIP(12)
    layout = wx.BoxSizer(wx.VERTICAL)
    message = wx.StaticText(dialog, label="Reset the audio, companion files, and conversion options for this batch and "
                                         "future downloads. Your saved presets, destination, and folder template "
                                         "will stay in place.")
    message.Wrap(dialog.FromDIP(370))
    layout.Add(message, 0, wx.EXPAND | wx.ALL, margin)
    actions = dialog.CreateStdDialogButtonSizer(wx.OK | wx.CANCEL)
    dialog.FindWindowById(wx.ID_OK).SetLabel("Restore Defaults")
    cancel = dialog.FindWindowById(wx.ID_CANCEL)
    cancel.SetDefault()
    layout.Add(actions, 0, wx.EXPAND | wx.LEFT | wx.RIGHT | wx.BOTTOM, margin)
    dialog.SetSizerAndFit(layout)
    dialog.CentreOnParent()
    cancel.SetFocus()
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
        raise ArchiveError("Check the folder and filename templates.")
    conversion = options.get("conversion", settings["conversion"])
    requested_format = "aaxc" if settings["api"]["format"] == "aaxcOnly" else "aax"
    paths = []
    if options["downloadAudio"]:
        original_format = source_format or requested_format
        if not options["convert"] or options["keepOriginal"]:
            if layout.keep_aax_filename and original_format == "aax" and source_format is None:
                paths.append(str(layout.directory(book, original_format)))
                paths.append("Uses Audible’s AAX filename when available.")
            else:
                paths.append(str(layout.destination(book, original_format)))
        if options["convert"]:
            for output in conversion_outputs(conversion):
                chapter = (1, "First Chapter") if output["chapter_mode"] == "separate" else ()
                paths.append(str(layout.destination(book, output["format"], *chapter, occupied=list(map(Path, paths)))))
    elif any(options[key] for key in ("downloadPDF", "downloadCover", "downloadChapters", "downloadAnnotations")):
        paths.append(str(layout.directory(book, source_format or "extras")))
    return paths


class DownloadDialog(wx.Dialog):
    def __init__(self, frame, books, options=None, title="Download As"):
        super().__init__(frame, title=title, style=wx.DEFAULT_DIALOG_STYLE | wx.RESIZE_BORDER)
        self.frame = frame
        self.settings = frame.settings
        self.presets = stored_presets(frame.settings)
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
        name = books[0]["title"] if len(books) == 1 else f"{len(books)} selected books"
        self.form.heading(name)
        if self.restart:
            self.form.note("Restart discards saved partial audio and downloads the selected books from the beginning.")
        self.preset_button = wx.Button(self.form, label="Apply Preset")
        self.preset_button.Bind(wx.EVT_BUTTON, self.show_presets)
        manage = wx.Button(self.form, label="Manage Presets")
        manage.Bind(wx.EVT_BUTTON, self.manage_presets)
        actions = wx.WrapSizer(wx.HORIZONTAL, wx.REMOVE_LEADING_SPACES)
        actions.Add(self.preset_button, 0, wx.RIGHT | wx.BOTTOM, self.FromDIP(6))
        actions.Add(manage)
        self.form.add_row(actions, wx.EXPAND)
        checks = {}
        for key, label in DOWNLOAD_CHOICES:
            checks[key] = self.form.check(self.options, key, label)
            checks[key].Bind(wx.EVT_CHECKBOX, self._update_preview)
        self.checks = checks
        self.download_audio = checks["downloadAudio"]
        self.convert = checks["convert"]
        self.keep_original = checks["keepOriginal"]
        self.download_audio.Enable(not self.restart)
        self.output_format = self.form.choice(self.conversion, "format", "Output format", OUTPUT_FORMATS)
        self.chapters = self.form.choice(self.conversion, "chapter_mode", "Chapters", CHAPTER_MODES)
        self.edit_conversions = self.form.button("Conversion Options…", self.conversion_options)
        self.upload_label = wx.StaticText(self.form, label="Conversion to upload")
        self.upload = self.form.row(self.upload_label, wx.Choice(self.form))
        self.upload.Bind(wx.EVT_CHOICE, lambda event: self.conversion.update(
            upload_id=output_id(conversion_outputs(self.conversion)[event.GetSelection()])))
        for control in (self.output_format, self.chapters):
            control.Bind(wx.EVT_CHOICE, self._update_preview)
        self.form.note("These options apply to this batch. Use as download defaults saves them for future downloads.")
        if self.restart:
            destination = wx.TextCtrl(self.form, value=self.options["destination"], style=wx.TE_READONLY)
            self.form.row(wx.StaticText(self.form, label="Save to"), destination)
        else:
            destination = self.form.choose_path(self.options, "destination", "Save to", folder=True)
            destination.Bind(wx.EVT_TEXT, self._update_preview)
        template = self.form.text(self.options, "folder_template", "Folder template",
                                  value=native_folder_template(self.options["folder_template"]),
                                  getter=native_folder_template)
        template.Bind(wx.EVT_TEXT, self._update_preview)
        self.form.note("Use fields such as {format}, {author}, {title}, and {asin}. Separate folders with a backslash.")
        self.open_after_saving = self.form.choice(self.options, "open_after_saving", "Open after saving", OPEN_AFTER_SAVING)
        self.form.heading("Example paths")
        self.preview = labeled(wx.TextCtrl(self.form, style=wx.TE_MULTILINE | wx.TE_READONLY,
                                           size=(-1, self.FromDIP(80))), "Example paths")
        self.form.add_row(self.preview, wx.EXPAND)
        self.form.complete()
        layout = wx.BoxSizer(wx.VERTICAL)
        layout.Add(self.form, 1, wx.EXPAND | wx.ALL, self.FromDIP(6))
        self.remember = wx.CheckBox(self, label="Use as download defaults")
        self.remember.SetToolTip("Save these options and destination for future downloads.")
        footer = wx.WrapSizer(wx.HORIZONTAL, wx.REMOVE_LEADING_SPACES)
        footer.Add(self.remember, 0, wx.ALIGN_CENTER_VERTICAL | wx.RIGHT, self.FromDIP(10))
        footer.AddStretchSpacer()
        buttons = self.CreateStdDialogButtonSizer(wx.OK | wx.CANCEL)
        self.primary = self.FindWindow(wx.ID_OK)
        self.primary.SetLabel("Restart" if self.restart else "Download")
        self.primary.SetDefault()
        footer.Add(buttons, 0, wx.ALIGN_CENTER_VERTICAL)
        layout.Add(footer, 0, wx.EXPAND | wx.ALL, self.FromDIP(10))
        self.SetSizer(layout)
        place_dialog(self, frame, preferred=(700, 660), minimum=(470, 370))
        self.Bind(wx.EVT_BUTTON, self._apply, id=wx.ID_OK)
        self._update_preview()

    def show_presets(self, event):
        menu = wx.Menu()
        try:
            for name in BUILT_IN_PRESETS:
                choice = menu.Append(wx.ID_ANY, name)
                menu.Bind(wx.EVT_MENU, lambda _event, title=name: self.apply_preset(title), choice)
            if self.presets:
                menu.AppendSeparator()
                for name in self.presets:
                    choice = menu.Append(wx.ID_ANY, name.replace("&", "&&"))
                    menu.Bind(wx.EVT_MENU, lambda _event, title=name: self.apply_preset(title), choice)
            event.GetEventObject().PopupMenu(menu)
        finally:
            menu.Destroy()

    def apply_preset(self, name):
        self.form.apply()
        if name in BUILT_IN_PRESETS:
            options, conversion = built_in_settings(name, self.options)
        else:
            preset = self.presets[name]
            options, conversion = preset["download"], preset["conversion"]
        self.apply_audio_options(options, conversion)

    def apply_audio_options(self, options, conversion):
        for key, control in self.checks.items():
            control.SetValue(bool(options[key]) or (key == "downloadAudio" and self.restart))
        self.conversion.clear()
        self.conversion.update(deepcopy(conversion))
        self.output_format.SetStringSelection(conversion["format"].upper())
        self.chapters.SetSelection(next(index for index, (mode, _) in enumerate(CHAPTER_MODES)
                                        if mode == conversion["chapter_mode"]))
        after = dict(OPEN_AFTER_SAVING)
        self.open_after_saving.SetStringSelection(after.get(options["open_after_saving"], after["off"]))
        self._update_preview()

    def conversion_options(self):
        self.form.apply()
        settings = {"conversion": deepcopy(self.conversion)}
        with wx.Dialog(self, title="Conversion Options", style=wx.DEFAULT_DIALOG_STYLE | wx.RESIZE_BORDER) as dialog:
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
                    wx.MessageBox(str(error), "Conversion Options", wx.OK | wx.ICON_ERROR, self)
                    continue
                self.apply_audio_options(self.options, settings["conversion"])
                break

    def manage_presets(self, event):
        menu = wx.Menu()
        try:
            save = menu.Append(wx.ID_ANY, "Save as Preset…")
            menu.Bind(wx.EVT_MENU, self.save_preset, save)
            if self.presets:
                for label, action in (("Rename Preset…", self.rename_preset), ("Remove Preset", self.remove_preset)):
                    submenu = wx.Menu()
                    menu.AppendSubMenu(submenu, label)
                    for name in self.presets:
                        choice = submenu.Append(wx.ID_ANY, name.replace("&", "&&"))
                        menu.Bind(wx.EVT_MENU, lambda _event, title=name, run=action: run(title), choice)
            menu.AppendSeparator()
            restore = menu.Append(wx.ID_ANY, "Restore Defaults…")
            menu.Bind(wx.EVT_MENU, self.restore_defaults, restore)
            event.GetEventObject().PopupMenu(menu)
        finally:
            menu.Destroy()

    def save_preset(self, _event):
        self.form.apply()
        try:
            ConversionOptions.read(self.conversion).validate()
        except ValueError as error:
            wx.MessageBox(str(error), "Check Conversion Options", wx.OK | wx.ICON_ERROR, self)
            return
        name = self.ask_preset_name("Save Download Preset")
        if name:
            preset = {
                "download": {key: self.options[key] for key in DEFAULT_DOWNLOAD},
                "conversion": deepcopy(self.conversion),
            }
            self.write_presets({**self.presets, name: preset})

    def ask_preset_name(self, title, current=None):
        with wx.TextEntryDialog(self, "Enter a unique name for these audio and companion file options.", title,
                                value=current or "") as dialog:
            while dialog.ShowModal() == wx.ID_OK:
                name = available_name(dialog.GetValue(), self.presets, excluding=current)
                if name:
                    return name
                wx.MessageBox("Use a unique name with up to 80 characters.", title, wx.OK | wx.ICON_WARNING, self)

    def rename_preset(self, current):
        name = self.ask_preset_name("Rename Download Preset", current)
        if name and name != current:
            self.write_presets({(name if key == current else key): preset for key, preset in self.presets.items()})

    def remove_preset(self, name):
        with wx.MessageDialog(self, f"Remove the download preset “{name}”?", "Remove Download Preset",
                              wx.YES_NO | wx.NO_DEFAULT | wx.ICON_QUESTION) as dialog:
            dialog.SetYesNoLabels("Remove", "Cancel")
            if dialog.ShowModal() == wx.ID_YES:
                self.write_presets({key: preset for key, preset in self.presets.items() if key != name})

    def restore_defaults(self, _event=None):
        with restore_download_defaults_dialog(self) as dialog:
            if dialog.ShowModal() != wx.ID_OK:
                return
        try:
            with save_settings_changes(self.frame):
                self.settings["download"].update(DEFAULT_DOWNLOAD)
                self.settings["conversion"].clear()
                self.settings["conversion"].update(DEFAULT_CONVERSION)
        except (OSError, ValueError) as error:
            wx.MessageBox(str(error), "Download Defaults Could Not Be Restored", wx.OK | wx.ICON_ERROR, self)
            return
        self.apply_audio_options(DEFAULT_DOWNLOAD, DEFAULT_CONVERSION)

    def write_presets(self, presets):
        try:
            with save_settings_changes(self.frame):
                self.settings["download_presets"] = presets
        except (OSError, ValueError) as error:
            wx.MessageBox(str(error), "Download Presets Could Not Be Saved", wx.OK | wx.ICON_ERROR, self)
        else:
            self.presets = presets

    def _preview_text(self):
        if not self.options["destination"].strip():
            raise ValueError("Choose where to save the files.")
        if self.options["downloadAudio"] and self.options["convert"]:
            ConversionOptions.read(self.conversion).validate()
        eligible = self.frame.downloadable_books(self.books, audio=self.options["downloadAudio"])
        if not eligible:
            raise ValueError("All selected titles are ignored for audio downloads.")
        files = [] if self.restart else self.frame.files_for_book(eligible[0])
        source = next((path.suffix.lstrip(".").casefold() for path in files if path.is_file()), None)
        paths = download_example_paths(self.settings, eligible[0], self.options, source)
        if not paths:
            raise ValueError("Choose audio or at least one companion file.")
        skipped = len(self.books) - len(eligible)
        if skipped:
            paths.insert(0, "One ignored title will be skipped." if skipped == 1 else f"{skipped} ignored titles will be skipped.")
        return "\n".join(paths)

    def _update_preview(self, event=None):
        self.form.apply()
        outputs = conversion_outputs(self.conversion)
        ids = [output_id(item) for item in outputs]
        picked = self.conversion.get("upload_id", ids[0])
        self.upload.Set(output_labels(self.conversion))
        self.upload.SetSelection(ids.index(picked) if picked in ids else wx.NOT_FOUND)
        self.upload.Show(len(outputs) > 1)
        self.upload_label.Show(len(outputs) > 1)
        self.form.Layout()
        self.form.FitInside()
        label = f"Convert to {output_formats(self.conversion)}"
        if self.convert.GetLabel() != label:
            self.convert.SetLabel(label)
            labeled(self.convert, label)
        self.convert.Enable(self.options["downloadAudio"])
        converting = self.options["downloadAudio"] and self.options["convert"]
        self.edit_conversions.Enable(converting)
        for control in (self.keep_original, self.output_format, self.chapters):
            control.Enable(converting and (control is self.keep_original or len(outputs) == 1))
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
            wx.MessageBox(str(error), "Check Download Options", wx.OK | wx.ICON_ERROR, self)
        else:
            self.EndModal(wx.ID_OK)


class TransfersPanel(WorkspacePanel):
    def __init__(self, parent, frame):
        super().__init__(parent)
        self.frame = frame
        self.batches = []
        self.rows = []
        self.active_batch = None
        self.layout = wx.BoxSizer(wx.VERTICAL)

        title = wx.StaticText(self, label="Downloads")
        title.SetFont(title.GetFont().Scale(1.4).Bold())
        margin = self.FromDIP(12)
        gap = self.FromDIP(8)
        self.layout.Add(title, 0, wx.LEFT | wx.TOP, margin)

        toolbar = wx.WrapSizer(wx.HORIZONTAL, wx.REMOVE_LEADING_SPACES)
        batch = wx.BoxSizer(wx.HORIZONTAL)
        batch.Add(wx.StaticText(self, label="Show"), 0, wx.ALIGN_CENTER_VERTICAL | wx.RIGHT, gap)
        self.show = wx.Choice(self)
        self.show.SetName("Show batch")
        self.show.Bind(wx.EVT_CHOICE, self._batch_selected)
        batch.Add(self.show, 1, wx.ALIGN_CENTER_VERTICAL)
        toolbar.Add(batch, 1, wx.ALIGN_CENTER_VERTICAL | wx.RIGHT | wx.BOTTOM, gap)
        self.actions = wx.Button(self, label="Download &Actions")
        self.actions.Bind(wx.EVT_BUTTON, lambda event: self.show_actions())
        toolbar.Add(self.actions, 0, wx.ALIGN_CENTER_VERTICAL | wx.RIGHT | wx.BOTTOM, gap)
        self.cancel_button = self._button(toolbar, "Cancel Batch", lambda: self.frame.queue.cancel())
        self.retry_button = self._button(toolbar, "Retry Incomplete", lambda: self.retry())
        self.show.SetToolTip("Choose the current transfer batch or an earlier batch.")
        self.actions.SetToolTip("Open commands for the selected transfers and saved files.")
        self.cancel_button.SetToolTip("Stop the current batch and keep its saved progress for a retry.")
        self.retry_button.SetToolTip("Retry failed or interrupted jobs in the displayed batch.")
        self.layout.Add(toolbar, 0, wx.EXPAND | wx.LEFT | wx.RIGHT | wx.TOP, margin)
        self.layout.AddSpacer(self.FromDIP(4))

        self.list = report_list(self, "Transfers", (
            ("Title", 165), ("Job", 85), ("Status", 105), ("Progress", 80), ("Details", 215),
        ), fill=4, style=wx.LC_HRULES)
        self.list.SetMinSize(self.FromDIP((100, 100)))
        self.list.Bind(wx.EVT_LIST_ITEM_RIGHT_CLICK, self._right_click)
        self.list.Bind(wx.EVT_CONTEXT_MENU, self._keyboard_context)
        self.list.Bind(wx.EVT_LIST_ITEM_ACTIVATED, lambda event: self.reveal())
        self.list.Bind(wx.EVT_KEY_DOWN, self._key)
        self.layout.Add(self.list, 1, wx.EXPAND | wx.LEFT | wx.RIGHT, margin)
        self.gauge = wx.Gauge(self, range=100)
        self.gauge.SetName("Batch progress")
        self.layout.Add(self.gauge, 0, wx.EXPAND | wx.TOP | wx.LEFT | wx.RIGHT, margin)
        self.summary = wx.StaticText(self, label="No transfers yet.")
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
        labels = ["Current Batch"]
        for batch in state["history"]:
            date = datetime.fromisoformat(batch["date"]).astimezone()
            labels.append(f"{date:%d %b %Y, %H:%M} · {len(batch['jobs'])} jobs")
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
            columns = (job["kind"], job["status"], f"{round(progress * 100)}%" if progress is not None and show_progress else "",
                       job["detail"])
            for column, value in enumerate(columns, 1):
                if self.list.GetItemText(index, column) != value:
                    self.list.SetItem(index, column, value)
        finished = sum(job["status"] not in {"Running", "Waiting"} for job in jobs)
        active = sum((job.get("progress") or 0) for job in jobs if job["status"] == "Running")
        self.gauge.SetValue(round((finished + active) * 100 / len(jobs)) if jobs else 0)
        self.gauge.Show(bool(jobs) and show_progress)
        text = f"{finished} of {len(jobs)} jobs finished" if jobs else "No transfers yet."
        if jobs and batch.get("date") and finished < len(jobs):
            from datetime import datetime, timezone
            elapsed = (datetime.now(timezone.utc) - datetime.fromisoformat(batch["date"]).astimezone()).total_seconds()
            if finished + active > 0 and elapsed > 2:
                seconds = max(0, int(elapsed * (len(jobs) / (finished + active) - 1)))
                text += f" · About {seconds // 60}m {seconds % 60}s left"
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
                text += f" · ~{source / 8000:.0f} MB source"
            if output_size:
                text += f" · ~{output_size / 8000:.0f} MB output"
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

        action("Cancel Selected Transfers", self.cancel_selected,
               current and any(job["status"] in {"Running", "Waiting"} for job in selected))
        action("Retry Selected Transfers\tCtrl+Shift+R", lambda: self.retry(selected=True),
               not active and any(job["status"] in RETRYABLE for job in selected))
        action("Retry with Activation Bytes…", self.retry_with_activation,
               not active and any(self.can_retry_with_activation(job) for job in selected))
        action("Restart Selected Downloads…\tCtrl+Shift+T", lambda: self.retry(selected=True, restart=True),
               not active and batch and any(self.can_restart(job, batch) for job in selected))
        action("Restart Incomplete Downloads…", lambda: self.retry(restart=True),
               not active and batch and any(self.can_restart(job, batch) for job in self.rows))
        menu.AppendSeparator()
        action("Show Output in File Explorer\tCtrl+Shift+F", self.reveal, available_outputs(selected))
        action("Open in Player", self.open_audio, available_outputs(selected, player=True))
        action("Show Partial Files\tCtrl+Shift+P", self.reveal_partial,
               batch and any(self.frame.runner.has_partial(job, batch["settings"]) for job in selected))
        action("Copy Errors\tCtrl+Shift+E", self.copy_errors, any(job["status"] in {"Failed", "Warning"} for job in selected))
        menu.AppendSeparator()
        action("Clear Completed", self.clear_completed, not active and any(job["status"] == "Completed" for job in self.rows))
        action("Remove from List\tDelete", self.remove_selected, not active and selected)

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
        message = ("Enter the eight hexadecimal activation characters for the selected AAX audio.\n"
                   "Leave blank to use the Audible account saved with each job.")
        return wx.PasswordEntryDialog(self, message, "Retry with Activation Bytes")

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
                self.frame.error("Enter eight hexadecimal activation characters or leave the field blank.",
                                 "Check the Activation Bytes")
            else:
                return
        self.retry_batch(batch["id"], identifiers, prepare_activation=prepare_activation)

    def retry(self, *, selected=False, restart=False):
        batch = self.shown_batch()
        if batch is None:
            return
        identifiers = {job["id"] for job in self.selected()} if selected else None
        if selected and not identifiers:
            return
        if restart:
            jobs = self.selected() if selected else batch["jobs"]
            identifiers = {job["id"] for job in jobs if self.can_restart(job, batch)}
            if not identifiers:
                self.frame.set_status("No partial audio is available to restart in this batch.")
                return
            with wx.MessageDialog(self, "Restart these downloads from the beginning? Partial audio will be removed.",
                                  "Restart Incomplete Downloads", wx.YES_NO | wx.NO_DEFAULT | wx.ICON_QUESTION) as dialog:
                if dialog.ShowModal() != wx.ID_YES:
                    return
        self.retry_batch(batch["id"], identifiers, restart=restart)

    def retry_batch(self, batch_id, identifiers, **options):
        if self.frame.queue.retry(batch_id, identifiers, **options):
            self.active_batch = None
            self.refresh()

    def reveal(self):
        paths = available_outputs(self.selected())
        if not paths:
            self.frame.set_status("No saved files are available for the selected jobs.")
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
            self.frame.set_status("No partial files are available for the selected jobs.")
        for folder in folders:
            self.frame.open_file(folder)

    def copy_errors(self):
        text = "\n".join(f"{job['title']}: {job['detail']}" for job in self.selected() if job["status"] in {"Failed", "Warning"})
        if text and wx.TheClipboard.Open():
            try:
                wx.TheClipboard.SetData(wx.TextDataObject(text))
            finally:
                wx.TheClipboard.Close()
