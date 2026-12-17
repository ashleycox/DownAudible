"""Preset commands shared by Downloads settings, Setup and Download As."""

import wx

from .download_presets import BUILT_IN_PRESETS, available_name, matching_preset, preset_values, resolve_preset, stored_presets


def restore_download_defaults_dialog(parent, *, batch=True):
    scope = "this batch and future downloads" if batch else "future downloads"
    return confirmation_dialog(parent, "Restore Download Defaults?", "Restore Defaults",
                               f"Reset the audio, companion files, and conversion options for {scope}. "
                               "Your saved presets, destination, and folder template will stay in place.")


def confirmation_dialog(parent, title, action, text):
    dialog = wx.Dialog(parent, title=title)
    margin = dialog.FromDIP(12)
    layout = wx.BoxSizer(wx.VERTICAL)
    message = wx.StaticText(dialog, label=text)
    message.Wrap(dialog.FromDIP(370))
    layout.Add(message, 0, wx.EXPAND | wx.ALL, margin)
    actions = dialog.CreateStdDialogButtonSizer(wx.OK | wx.CANCEL)
    dialog.FindWindow(wx.ID_OK).SetLabel(action)
    cancel = dialog.FindWindow(wx.ID_CANCEL)
    dialog.SetEscapeId(wx.ID_CANCEL)
    cancel.SetDefault()
    layout.Add(actions, 0, wx.EXPAND | wx.LEFT | wx.RIGHT | wx.BOTTOM, margin)
    dialog.SetSizerAndFit(layout)
    dialog.CentreOnParent()
    cancel.SetFocus()
    return dialog


class PresetActions:
    """Hosts provide draft values, apply_audio_options and their own save boundary."""

    def add_preset_actions(self, form, editor, *, batch=False):
        self.batch = batch
        self.preset_editor = editor
        self.presets = stored_presets(self.settings)
        self.presets_changed = False
        self.preset_name = self.settings.get("default_download_preset")
        actions = wx.WrapSizer(wx.HORIZONTAL, wx.REMOVE_LEADING_SPACES)
        buttons = [("Apply Preset" if batch else "Set Default Preset", self.show_presets,
                    "Choose the audio, companion files and conversions to use."),
                   ("Manage Presets", self.manage_presets, "Save, edit, rename or remove a preset or restore defaults.")]
        if batch:
            buttons.append(("Apply Defaults", self.apply_defaults,
                            "Use your current download settings, destination and folder template for this batch."))
        for label, action, tip in buttons:
            button = wx.Button(form, label=label)
            button.Bind(wx.EVT_BUTTON, action)
            button.SetToolTip(tip)
            actions.Add(button, 0, wx.RIGHT | wx.BOTTOM, self.FromDIP(6))
        form.add_row(actions, wx.EXPAND)

    def apply_defaults(self, _event=None):
        self.preset_name = self.settings.get("default_download_preset")
        self.reset_batch()

    def apply_preset(self, name):
        options, conversion = resolve_preset(name, self.presets, self.current_values()[0])
        self.preset_name = name
        self.apply_audio_options(options, conversion)

    def current_preset(self):
        return matching_preset(self.preset_name, self.presets, *self.current_values())

    def save_preset(self, _event):
        try:
            preset = preset_values(*self.current_values())
        except ValueError as error:
            wx.MessageBox(str(error), "Check Download Options", wx.OK | wx.ICON_ERROR, self)
            return
        name = self.ask_preset_name("Save Download Preset")
        if name and self.write_presets({**self.presets, name: preset}) and self.batch:
            self.preset_name = name

    def edit_preset(self, current):
        active = self.settings.get("default_download_preset") if self.batch else self.current_preset()
        with self.preset_editor(self, self.frame, current, self.presets[current], current == active) as dialog:
            if dialog.ShowModal() == wx.ID_OK:
                self.write_presets({**self.presets, current: dialog.result}, changed=current, renamed=current)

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

    def manage_presets(self, event):
        menu = wx.Menu()
        try:
            save = menu.Append(wx.ID_ANY, "Save as Preset…")
            menu.Bind(wx.EVT_MENU, self.save_preset, save)
            if self.presets:
                for label, action in (("Edit Preset…", self.edit_preset), ("Rename Preset…", self.rename_preset),
                                      ("Remove Preset", self.remove_preset)):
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

    def ask_preset_name(self, title, current=None):
        prompt = "Enter a unique name for these download options, conversions and Audiobookshelf choice."
        with wx.TextEntryDialog(self, prompt, title, value=current or "") as dialog:
            while dialog.ShowModal() == wx.ID_OK:
                name = available_name(dialog.GetValue(), self.presets, excluding=current)
                if name:
                    return name
                wx.MessageBox("Use a unique name with up to 80 characters.", title, wx.OK | wx.ICON_WARNING, self)

    def rename_preset(self, current):
        name = self.ask_preset_name("Rename Download Preset", current)
        if name and name != current:
            self.write_presets({(name if key == current else key): preset for key, preset in self.presets.items()},
                               changed=current, renamed=name)

    def remove_preset(self, name):
        prompt = f"Remove the download preset “{name}”? Your download settings and files will stay in place."
        with wx.MessageDialog(self, prompt, "Remove Download Preset",
                              wx.YES_NO | wx.NO_DEFAULT | wx.ICON_QUESTION) as dialog:
            dialog.SetYesNoLabels("Remove", "Cancel")
            if dialog.ShowModal() == wx.ID_YES:
                self.write_presets({key: preset for key, preset in self.presets.items() if key != name}, changed=name)
