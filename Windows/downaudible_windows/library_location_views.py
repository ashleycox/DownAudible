"""Choose the library before creating the frame, its watchers or its queues."""
from pathlib import Path

import wx

from .localization import tr
from .live_library import LibraryStore, exists, recover_location
from .state import read_json


def choose(home, parent=None):
    local = read_json(home / "LocalLibrary.json")
    choices = [tr("Open Library…"), tr("Create Library…")]
    if local:
        choices.append(tr("Open Local Library"))
    with wx.SingleChoiceDialog(parent, tr("Select a library to open."), tr("Choose Library"), choices) as dialog:
        if dialog.ShowModal() != wx.ID_OK:
            return None
        selection = dialog.GetSelection()
    if selection == 2:
        return local, False
    with wx.DirDialog(parent, tr("Choose the folder containing DownAudible Library") if not selection
                      else tr("Create Library"), style=wx.DD_DEFAULT_STYLE) as dialog:
        if dialog.ShowModal() != wx.ID_OK:
            return None
        root = Path(dialog.GetPath()).resolve()
    return dict(root=str(root), portable=True), selection == 1


def open_library(home, requested=None):
    location = read_json(home / "CurrentLibrary.json")
    create = False
    if requested is None and wx.GetKeyState(wx.WXK_SHIFT):
        requested = choose(home)
    if requested:
        location, create = requested
    while True:
        try:
            if location and "data" in location and recover_location(home, location):
                wx.MessageBox(tr("The last saved library location has been restored. Review both folders before removing "
                              "any duplicate files."), tr("Interrupted Library Move"), wx.OK | wx.ICON_INFORMATION)
            return LibraryStore.open(home, location, create=create)
        except (OSError, ValueError) as error:
            if isinstance(error, PermissionError) and location and not create:
                if wx.MessageBox(tr("This library is in use or not writable. Open read only?"), tr("Open Library"),
                                 wx.YES_NO | wx.ICON_QUESTION) == wx.YES:
                    try:
                        return LibraryStore.open(home, location, read_only=True)
                    except (OSError, ValueError):
                        pass
            with wx.SingleChoiceDialog(None, str(error), tr("Cannot Open Library"),
                                       [tr("Retry"), tr("Locate…"), tr("Choose Library…"), tr("Quit")]) as dialog:
                if dialog.ShowModal() != wx.ID_OK or dialog.GetSelection() == 3:
                    return None
                choice = dialog.GetSelection()
            if choice == 1 and location:
                with wx.DirDialog(None, tr("Locate Library")) as picker:
                    if picker.ShowModal() == wx.ID_OK:
                        location = dict(location, root=picker.GetPath())
            elif choice == 2 and (result := choose(home)):
                location, create = result


def change_destination(frame):
    store = frame.store
    settings = frame.settings
    root = Path(settings["archive_root"]).resolve()
    portable = settings["keep_library_together"]
    if root == store.root and portable == store.portable:
        return
    settings.update(archive_root=str(store.root), keep_library_together=store.portable)
    if frame.queue.pending or frame.library._refresh_request or store.read_only:
        raise ValueError(tr("Wait for current work to finish and open a writable library."))
    if root != store.root and exists(root):
        if wx.MessageBox(tr("This folder contains a library. Open it separately?"), tr("Open Library"),
                         wx.YES_NO | wx.ICON_QUESTION, frame) == wx.YES:
            wx.CallAfter(frame.choose_library, (dict(root=str(root), portable=True), False))
        raise ValueError(tr("The current destination has not changed."))
    store.save(settings, frame.library.catalogue)
    groups = [g for p in store.document["profiles"] for g in p["groups"]]
    managed = [g for g in groups if g["managed"]]
    move = False
    if root != store.root and (managed or store.portable):
        count = sum(len(g["paths"]) for g in managed)
        size = sum(sum(g["sizes"]) for g in managed)
        detail = (tr("Move {0} managed files ({1} bytes) to {2}?\n{3} linked or unowned groups stay in place. Using the new folder for new files only keeps existing books on the old drive.", count, f'{size:,}', root, len(groups) - len(managed))
                  + (tr("\nThe catalogue moves to the new folder.") if portable else ""))
        with wx.MessageDialog(frame, detail, tr("Move Library Files?"), wx.YES_NO | wx.CANCEL | wx.ICON_QUESTION) as dialog:
            dialog.SetYesNoLabels(tr("Move Files"), tr("Use for New Files Only"))
            answer = dialog.ShowModal()
            if answer == wx.ID_CANCEL:
                raise ValueError(tr("The destination has not changed."))
            move = answer == wx.ID_YES
        if move and any(item["status"] == "Uploading" for item in frame.audiobookshelf.snapshot()):
            raise ValueError(tr("Finish pending Audiobookshelf uploads before moving files."))
    frame._moving = True
    try:
        result = frame.archive_tools.run(tr("Change Library Location"), lambda cancel: store.relocate(
            settings, root, portable, move, client=frame.library.client, cancel=cancel,
            queues=(frame.queue, frame.audiobookshelf, frame.runner)))
        if result is None and (store.root != root or store.portable != portable):
            raise ValueError(tr("The destination has not changed."))
        if result:
            frame.error(tr("Imported the files but could not recycle these originals.\n") + "\n".join(result),
                        tr("Some Originals Remain"))
        frame._load_receipts()
        frame.library.render()
    finally:
        frame._moving = False
