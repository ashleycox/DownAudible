"""Native, keyboard-accessible reviews for the active library."""
import base64
from io import BytesIO
from pathlib import Path

import wx

from . import maintenance as work
from .audiobookshelf import ShelfClient, ShelfError
from .dialog_layout import place_window
from .state import read_json

SERVER_FILTERS = {"Missing on Audiobookshelf": "Missing", "Different edition": "Different edition"}
SCOPES = ["All books", "Needs work", *SERVER_FILTERS]
RULES = ["Purchased", "Audible Plus", "No Longer Listed", "Missing original", "Missing PDF",
         "Missing conversions", "Saved locally"]


def confirm(owner, text, title):
    return wx.MessageBox(text, title, wx.YES_NO | wx.NO_DEFAULT | wx.ICON_QUESTION, owner) == wx.YES


class ArchiveReview(wx.Dialog):
    def __init__(self, frame, request, rows):
        super().__init__(frame, title="Archive Completeness", style=wx.DEFAULT_DIALOG_STYLE | wx.RESIZE_BORDER)
        self.frame, self.request, self.rows = frame, request, rows
        self.owner = frame.library.active_account_id
        self.collections = frame.settings.setdefault("collections", {}).setdefault(self.owner, {})
        self.rules = RULES + [o["id"] for o in request["outputs"]]
        self.labels = RULES + ["Missing " + o["label"] for o in request["outputs"]]
        box = wx.BoxSizer(wx.VERTICAL)
        filters = wx.BoxSizer(wx.HORIZONTAL)
        self.scope = wx.Choice(self, name="Collection")
        self.filters()
        self.scope.Bind(wx.EVT_CHOICE, self.render)
        filters.Add(self.scope, 1, wx.RIGHT, 6)
        for title, action in (("New Smart Collection…", self.create), ("Remove Collection", self.remove)):
            filters.Add(self.button(title, action), 0, wx.RIGHT, 5)
        box.Add(filters, 0, wx.ALL | wx.EXPAND, 10)
        self.list = wx.ListCtrl(self, style=wx.LC_REPORT, name="Archive copies")
        for name in ["Title", "Original", *(o["label"] for o in request["outputs"]), "PDF", "Audiobookshelf", "No longer listed"]:
            self.list.AppendColumn(name, width=self.FromDIP(235 if name == "Title" else 145))
        box.Add(self.list, 1, wx.EXPAND | wx.LEFT | wx.RIGHT, 10)
        self.summary = wx.StaticText(self)
        box.Add(self.summary, 0, wx.ALL, 10)
        actions = wx.WrapSizer()
        for title, action in (("Complete Selected", self.complete), ("Complete Archive…", self.complete_all),
                              ("Compare Audiobookshelf", self.compare), ("Upload Missing…", self.upload),
                              ("Manage Files…", self.files), ("Close", lambda: self.EndModal(wx.ID_CLOSE))):
            actions.Add(self.button(title, action), 0, wx.ALL, 4)
        box.Add(actions, 0, wx.ALL | wx.EXPAND, 6)
        self.SetSizer(box)
        place_window(self, (1020, 560), (490, 350))
        self.render()
        self.list.SetFocus()

    def button(self, title, action):
        button = wx.Button(self, label=title)
        button.Bind(wx.EVT_BUTTON, lambda event: self.frame.guard(action))
        return button

    def filters(self):
        self.scope.Set([*SCOPES, *self.labels, *self.collections])
        self.scope.SetSelection(0)

    def render(self, event=None):
        index = self.scope.GetSelection()
        custom = index - len(self.rules) - len(SCOPES)
        rules = (list(self.collections.values())[custom] if custom >= 0 else
                 [self.rules[index - len(SCOPES)]] if index >= len(SCOPES) else [])
        server = SERVER_FILTERS.get(self.scope.GetStringSelection())
        self.visible = [row for row in self.rows if work.matches_collection(row, rules)
                        and (not server or row.get("server") == server)
                        and (index != 1 or row["needOriginal"] or row["needPDF"] or row["missing"])]
        self.list.DeleteAllItems()
        for i, row in enumerate(self.visible):
            self.list.InsertItem(i, row["title"])
            values = ["Saved" if row["original"] else "Missing",
                      *("Missing" if o["id"] in row["missing"] else "Saved" for o in self.request["outputs"]),
                      "Saved" if row["pdf"] else "Missing" if row["hasPDF"] else "—",
                      row.get("server", "Unchecked"), (row["removedOn"] or "")[:10] or "—"]
            for column, value in enumerate(values, 1):
                self.list.SetItem(i, column, value)
        estimate = sum(r["estimatedBytes"] for r in self.visible)
        self.summary.SetLabel(f"{len(self.visible)} books. Estimated additional audio {estimate / 1e9:.2f} GB where duration is known.")
        if self.visible:
            self.list.Select(0)

    def selected(self):
        return [r for i, r in enumerate(self.visible) if self.list.IsSelected(i)]

    def create(self):
        with wx.MultiChoiceDialog(self, "Match all selected conditions", "Smart Collection", self.labels) as chooser:
            if chooser.ShowModal() != wx.ID_OK or not chooser.GetSelections():
                return
            rules = [self.rules[i] for i in chooser.GetSelections()]
        name = wx.GetTextFromUser("Collection name", "Smart Collection", parent=self).strip()
        if not name or name in self.scope.GetStrings() or self.frame.store.read_only:
            return
        self.collections[name] = rules
        self.frame.save_settings()
        self.filters()
        self.scope.SetSelection(self.scope.GetCount() - 1)
        self.render()

    def remove(self):
        index = self.scope.GetSelection() - len(self.rules) - len(SCOPES)
        if index >= 0 and not self.frame.store.read_only and confirm(self, "Remove this collection? All books will be kept.", "Remove Collection"):
            self.collections.pop(list(self.collections)[index])
            self.frame.save_settings()
            self.filters()
            self.render()

    def complete(self):
        self.queue(self.selected())

    def complete_all(self):
        self.queue(self.visible)

    def queue(self, rows):
        if rows and confirm(self, f"Fill missing copies for up to {len(rows)} books? Saved originals are used first. "
                            "Ignored and unlisted books are skipped.", "Complete Archive"):
            count = work.complete(self.frame, rows)
            if count:
                self.EndModal(wx.ID_OK)
            else:
                self.summary.SetLabel("No eligible missing copies. Check account access and the queue.")

    def files(self):
        if self.selected():
            self.frame.open_archive_files(self.selected()[0]["asin"])

    def compare(self):
        queue = self.frame.audiobookshelf
        target = queue.target
        if not target or not queue.token:
            raise ValueError("Connect to Audiobookshelf in Settings first.")
        client = ShelfClient(target.server, queue.token)
        titles = self.request["profile"]["books"] + self.request["profile"].get("retired", [])
        books = {book["asin"]: book for book in titles}
        rows = self.rows if self.scope.GetStringSelection() in SERVER_FILTERS else self.visible
        def check(cancel):
            for row in rows:
                if cancel.is_set():
                    return False
                book = books[row["asin"]]
                try:
                    row["server"] = client.compare(target, book)
                except ShelfError as error:
                    row["server"] = str(error)
            return True
        self.frame.archive_tools.run("Compare Audiobookshelf", check, parent=self)
        self.render()

    def upload(self):
        from .audiobookshelf import archive_upload, receipt_index
        from .state import output_id
        settings = self.frame.settings
        profile = settings["conversion"]
        chosen = profile.get("upload_id", output_id(profile))
        queue = self.frame.audiobookshelf
        target = queue.target
        if not target or not queue.token:
            raise ValueError("Connect to Audiobookshelf in Settings first.")
        root = Path(self.request["root"]).resolve()
        receipts = receipt_index(self.frame.data_dir / "Receipts", self.owner, root)
        items = []
        for row in self.visible:
            if row.get("server") != "Missing" or chosen not in row["choices"]:
                continue
            book = next((b for b in self.frame.library.books if b["asin"] == row["asin"]), None)
            if book:
                records = receipts.get(row["asin"], [])
                paths = [root / name for name in row["choices"][chosen]]
                items.append(archive_upload(book, [dict(groups={"conversion": paths}), *records], root,
                                            include_pdf=settings["audiobookshelf"]["include_pdf"]))
        if not items:
            self.summary.SetLabel("Compare first. Only missing books with the selected conversion can be queued.")
        elif confirm(self, f"Upload {len(items)} missing books to {target.library_name}?", "Upload Missing"):
            queue.enqueue(items, expected_target=target)
            self.EndModal(wx.ID_OK)


def review(frame):
    if frame.store and not frame.store.read_only:
        frame.save_library()
    request = work.audit_request(frame)
    result = frame.archive_tools.run("Check Archive", lambda cancel: work.service.audit(request))
    if result:
        with ArchiveReview(frame, request, result["rows"]) as dialog:
            dialog.ShowModal()


def storage(frame, choices=None):
    work.maintenance_ready(frame)
    choices = choices or frame.settings["background"]
    request = dict(work.storage_request(frame), age=choices["age"], duplicates=choices["duplicates"])
    result = frame.archive_tools.run("Review Storage", lambda cancel: work.service.storage(request))
    if not result:
        return
    totals = result["totals"]
    items = [item for item in result["items"] if item["kind"] != "Partial" or choices["partials"]]
    with wx.Dialog(frame, title="Storage and Cleanup", style=wx.DEFAULT_DIALOG_STYLE | wx.RESIZE_BORDER) as dialog:
        layout = wx.BoxSizer(wx.VERTICAL)
        for message in (f"{sum(totals.values())/1e9:.2f} GB used by library files. {result['free']/1e9:.2f} GB free.",
                        "   ".join(f"{key} {value/1e6:.1f} MB" for key, value in sorted(totals.items())),
                        "Select verified duplicates or old partial downloads. Protected files stay in place."):
            layout.Add(wx.StaticText(dialog, label=message), 0, wx.ALL, 8)
        labels = [f"{item['kind']} · {item['size']/1e6:.1f} MB · {item['path']}" +
                  (f" · Keep {item['keep']}" if item.get("keep") else "") +
                  ("" if item["safe"] else " · Protected") for item in items]
        listing = wx.CheckListBox(dialog, choices=labels, name="Cleanup candidates")
        listing.Bind(wx.EVT_CHECKLISTBOX, lambda e: listing.Check(e.GetInt(), False) if not items[e.GetInt()]["safe"] else None)
        layout.Add(listing, 1, wx.EXPAND | wx.ALL, 10)
        layout.Add(dialog.CreateStdDialogButtonSizer(wx.OK | wx.CANCEL), 0, wx.EXPAND | wx.ALL, 8)
        dialog.FindWindowById(wx.ID_OK).SetLabel("Review Cleanup…")
        dialog.SetSizer(layout)
        place_window(dialog, (780, 480), (460, 320))
        if dialog.ShowModal() != wx.ID_OK:
            return
        selected = [item for i, item in enumerate(items) if listing.IsChecked(i) and item["safe"]]
    if selected and confirm(frame, f"Move {len(selected)} files ({sum(i['size'] for i in selected)/1e6:.1f} MB) "
                            "to the Recycle Bin? Partial downloads will restart from the beginning.", "Clean Up"):
        run_changes(frame, "Clean Up", lambda: work.cleanup(frame, selected))


def run_changes(frame, title, action):
    work.maintenance_ready(frame)
    frame._maintenance = True
    try:
        return frame.archive_tools.run(title, lambda cancel: action(), cancellable=False)
    finally:
        frame._maintenance = False
        frame.recheck_saved_files()


def reorganise(frame, undo=False):
    work.maintenance_ready(frame)
    root = frame.store.root
    if undo:
        saved = read_json(frame.data_dir / "Reorganisation.json")
        if not saved or saved["root"] != str(root) or saved["library"] != frame.store.document["libraryID"]:
            raise ValueError("No reorganisation to undo in this folder.")
        changes = saved["changes"]
    else:
        changes = frame.archive_tools.run("Plan Reorganisation", lambda cancel: work.plan(frame))
    if not changes:
        frame.set_status("No managed files need moving.")
        return
    names = work.Counter(item["destination"].casefold() for item in changes)
    for change in changes:
        file = change["destination"]
        change["conflict"] = names[file.casefold()] > 1 or (root / file).exists()
    rows = [("Conflict · " if c["conflict"] else "") + f"{c['path']} → {c['destination']}" for c in changes]
    safe = [item for item in changes if not item["conflict"]]
    if frame.archive_tools.review("Undo Reorganisation" if undo else "Reorganise Library",
            f"{len(safe)} moves. {len(changes)-len(safe)} conflicts will be skipped. Linked files stay in place.",
            rows, "Move Files") and safe:
        run_changes(frame, "Move Files", lambda: work.apply_plan(frame, safe))


def edit_metadata(frame, book):
    work.maintenance_ready(frame)
    owner, asin = frame.library.active_account_id, book["asin"]
    if frame.library.all_accounts:
        raise ValueError("Choose the book’s account first.")
    saved = frame.settings["edits"].setdefault(owner, {})
    fields = dict(saved.get(asin, {}))
    dialog, inputs, apply = metadata_dialog(frame, book, fields)
    with dialog:
        if dialog.ShowModal() != wx.ID_OK:
            return
        fields.update({key: control.GetValue().strip() for key, control in inputs.items()})
        update = apply.GetValue()
    if not fields["title"]:
        raise ValueError("Enter a title.")
    if update:
        profile = work.audit_request(frame)["profile"]
        changes = [dict(path=name, size=size, chapter=len(g["paths"]) > 1)
                   for g in profile["groups"] if g["asin"] == asin and g["kind"] == "converted" and g["managed"] and g["complete"]
                   for name, size in zip(g["paths"], g["sizes"])]
        if changes:
            def tag():
                result = work.service.run(dict(action="tags", root=str(frame.store.root), encoder=str(frame.tools.ffmpeg),
                                               metadata=fields, changes=changes))
                if result.get("problem"):
                    raise ValueError(result["problem"])
                work.remap_receipts(frame, {}, {item["path"]: item["size"] for item in result["items"]}, [])
                return True
            if not run_changes(frame, "Update Metadata", tag):
                return
    frame.settings["edits"].setdefault(owner, {})[asin] = fields
    frame.save_settings()
    frame.library.show_cached_catalogue()


def metadata_dialog(frame, book, fields):
    dialog = wx.Dialog(frame, title="Edit Metadata", style=wx.DEFAULT_DIALOG_STYLE | wx.RESIZE_BORDER)
    layout = wx.BoxSizer(wx.VERTICAL)
    inputs = {}
    for key, label in (("title", "Title"), ("authors", "Authors"), ("narrators", "Narrators"),
                       ("series", "Series"), ("seriesSequence", "Series number")):
        value = book.get(key) or ""
        control = wx.TextCtrl(dialog, value="; ".join(value) if isinstance(value, list) else value, name=label)
        inputs[key] = control
        layout.Add(wx.StaticText(dialog, label=label), 0, wx.LEFT | wx.TOP, 8)
        layout.Add(control, 0, wx.EXPAND | wx.ALL, 8)
    layout.Add(wx.StaticText(dialog, label="Separate names with a semicolon."), 0, wx.ALL, 8)
    cover = wx.Button(dialog, label="Replace Artwork…" if fields.get("artwork") else "Choose Artwork…")
    def choose(event):
        from PIL import Image
        with wx.FileDialog(dialog, "Choose Artwork", wildcard="Artwork|*.png;*.jpg;*.jpeg", style=wx.FD_OPEN) as chooser:
            if chooser.ShowModal() == wx.ID_OK:
                with Image.open(chooser.GetPath()) as image:
                    image.thumbnail((1200, 1200))
                    data = BytesIO()
                    image.convert("RGB").save(data, "JPEG", quality=90)
                    fields["artwork"] = base64.b64encode(data.getvalue()).decode()
                    cover.SetLabel("Replace Artwork…")
    cover.Bind(wx.EVT_BUTTON, lambda event: frame.guard(choose, event))
    layout.Add(cover, 0, wx.ALL, 8)
    apply = wx.CheckBox(dialog, label="Also update saved conversions and keep the original files for recovery")
    layout.Add(apply, 0, wx.ALL, 8)
    layout.Add(dialog.CreateStdDialogButtonSizer(wx.OK | wx.CANCEL), 0, wx.EXPAND | wx.ALL, 8)
    dialog.SetSizerAndFit(layout)
    return dialog, inputs, apply
