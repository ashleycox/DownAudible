"""Login, tray and background work for desktop sessions."""
import ctypes
from copy import deepcopy
from pathlib import Path
import os
import subprocess
from threading import Thread
from time import monotonic

import wx
import wx.adv

from .localization import tr
from . import maintenance
from .desktop import LINUX, set_autostart
from .pacing import waiting


class LinuxOpenWindowSignal:
    """An abstract Unix datagram socket vanishes when the owner exits."""

    def __init__(self, profile):
        import socket
        self.address = f"\0downaudible-{os.getuid()}-{profile}"
        self.sock = socket.socket(socket.AF_UNIX, socket.SOCK_DGRAM)
        self.sock.setblocking(False)

    def claim(self):
        import errno
        try:
            self.sock.bind(self.address)
            return True
        except OSError as error:
            if error.errno != errno.EADDRINUSE:
                raise
            return False

    def request(self):
        try:
            return bool(self.sock.sendto(b"open", self.address))
        except OSError:
            return False

    def listen(self, frame):
        def poll(event):
            try:
                if self.sock.recv(16) == b"open" and not frame._closed:
                    frame.show_main_window()
            except BlockingIOError:
                pass
        timer = frame.open_window_timer = wx.Timer(frame)
        frame.Bind(wx.EVT_TIMER, poll, timer)
        timer.Start(500)

    def close(self):
        self.sock.close()


class OpenWindowSignal:
    """A per-profile, per-session event lets Explorer reopen a hidden instance."""
    def __init__(self, profile):
        from ctypes import wintypes
        kernel = ctypes.WinDLL("kernel32", use_last_error=True)
        kernel.CreateEventW.argtypes = (ctypes.c_void_p, wintypes.BOOL, wintypes.BOOL, wintypes.LPCWSTR)
        kernel.CreateEventW.restype = wintypes.HANDLE
        kernel.SetEvent.argtypes = kernel.CloseHandle.argtypes = (wintypes.HANDLE,)
        kernel.WaitForSingleObject.argtypes = (wintypes.HANDLE, wintypes.DWORD)
        kernel.WaitForSingleObject.restype = wintypes.DWORD
        self.kernel = kernel
        self.handle = kernel.CreateEventW(None, False, False, f"Local\\DownAudible-Open-{profile}")

    def request(self):
        return bool(self.handle and self.kernel.SetEvent(self.handle))

    def listen(self, frame):
        if not self.handle:
            return
        def poll(event):
            if not frame._closed and self.kernel.WaitForSingleObject(self.handle, 0) == 0:
                frame.show_main_window()
        timer = frame.open_window_timer = wx.Timer(frame)
        frame.Bind(wx.EVT_TIMER, poll, timer)
        timer.Start(500)

    def close(self):
        if self.handle:
            self.kernel.CloseHandle(self.handle)
            self.handle = None


def login(frame):
    if frame.demo:
        return
    if LINUX:
        set_autostart(frame.settings["background"]["login"], Path(__file__).resolve().parents[2] / "Linux/downaudible")
        return
    if os.name != "nt":
        return
    import winreg
    command = frame.resource_dir.parent / "DownAudible.exe"
    with winreg.CreateKey(winreg.HKEY_CURRENT_USER, r"Software\Microsoft\Windows\CurrentVersion\Run") as key:
        if frame.settings["background"]["login"]:
            if not command.is_file():
                raise ValueError("Start the packaged app to enable login.")
            winreg.SetValueEx(key, "DownAudible", 0, winreg.REG_SZ, f'"{command}"')
        else:
            try:
                winreg.DeleteValue(key, "DownAudible")
            except FileNotFoundError:
                pass


class Tray(wx.adv.TaskBarIcon):
    def __init__(self, frame):
        super().__init__()
        self.frame = frame
        icon = frame.app_icon
        if icon.IsOk():
            self.SetIcon(icon, "DownAudible")
        self.Bind(wx.adv.EVT_TASKBAR_LEFT_DCLICK, lambda event: self.open())

    def open(self):
        self.frame.Show()
        self.frame.Iconize(False)
        self.frame.Raise()
        self.frame.SetFocus()

    def quit(self):
        self.frame._full_exit = True
        if not self.frame.Close():
            self.frame._full_exit = False

    def CreatePopupMenu(self):
        menu = wx.Menu()
        status = self.frame._latest_status or tr("Ready")
        batch = self.frame.queue.snapshot().get("current")
        if batch and self.frame.queue.pending:
            jobs = batch["jobs"]
            finished = sum(job["status"] not in ("Running", "Waiting") for job in jobs)
            status = next((job["detail"] for job in jobs if job.get("detail", "").startswith("Waiting for ")),
                          tr("Downloads and conversions. {0} of {1} finished.", finished, len(jobs)))
        menu.Append(wx.ID_ANY, status.replace("&", "&&")[:120]).Enable(False)
        menu.AppendSeparator()
        for title, action in ((tr("Open DownAudible"), self.open), (tr("DownAudible Settings…"), self.frame.show_settings),
                              (tr("Quit DownAudible"), self.quit)):
            item = menu.Append(wx.ID_ANY, title)
            menu.Bind(wx.EVT_MENU, lambda event, fn=action: wx.CallAfter(fn), item)
        return menu


class ChangeMonitor:
    """Use recursive directory notifications and an occasional fallback scan."""
    def __init__(self):
        self.handles = []
        self.folders = ()
        self.next = 0
        if os.name == "nt":
            from ctypes import wintypes as win
            self.api = ctypes.WinDLL("kernel32", use_last_error=True)
            self.api.FindFirstChangeNotificationW.argtypes = (win.LPCWSTR, win.BOOL, win.DWORD)
            self.api.FindFirstChangeNotificationW.restype = win.HANDLE
            self.api.WaitForSingleObject.argtypes = (win.HANDLE, win.DWORD)
            self.api.FindNextChangeNotification.argtypes = (win.HANDLE,)
            self.api.FindCloseChangeNotification.argtypes = (win.HANDLE,)

    def close(self):
        for handle in self.handles:
            self.api.FindCloseChangeNotification(handle)
        self.handles.clear()
        self.folders = ()

    def changed(self, folders):
        now = monotonic()
        if folders != self.folders or now >= self.next:
            self.close()
            self.folders = folders
            if os.name == "nt":
                for folder in folders:
                    handle = self.api.FindFirstChangeNotificationW(str(folder), True, 0x1B)
                    if handle and handle != ctypes.c_void_p(-1).value:
                        self.handles.append(handle)
            self.next = now + (900 if len(self.handles) == len(folders) else 30)
            return True
        for handle in self.handles:
            if self.api.WaitForSingleObject(handle, 0) != 258:
                if not self.api.FindNextChangeNotification(handle):
                    self.close()
                return True
        return False


class Background:
    def __init__(self, frame):
        self.frame = frame
        self.tray = None
        self.monitor = ChangeMonitor()
        self.due = 0
        self.checking = False
        self.status = tr("Ready")
        self.apply()

    def apply(self):
        frame = self.frame
        config = frame.settings["background"]
        frame.queue.automation_changed(config)
        if frame.demo:
            return
        if config["hidden"] or config["tray"] or config["login"]:
            if not self.tray:
                if LINUX and not wx.adv.TaskBarIcon.IsAvailable():
                    frame.set_status(tr("The system tray is unavailable. DownAudible will stay visible."))
                    return
                self.tray = Tray(frame)
                if not self.tray.IsIconInstalled():
                    self.tray.Destroy()
                    self.tray = None
                    frame.set_status(tr("The system tray is unavailable. DownAudible will stay visible."))
        elif self.tray:
            self.tray.open()
            self.tray.Destroy()
            self.tray = None
        self.due = 0

    def report(self, message):
        self.status = message
        self.frame.set_status(message)

    def check_now(self):
        self.due = 0
        self.tick(manual=True)

    def tick(self, *, manual=False):
        frame = self.frame
        config = frame.settings["background"]
        account = frame.library.active_account_id
        if (not frame.store or frame.store.read_only or not account or frame.library.all_accounts or self.checking or frame.queue.pending
                or frame.library._refresh_request or frame._maintenance or frame._moving or not frame.library.is_signed_in(account)
                or monotonic() < self.due or not (config["purchases"] or config["convert"])):
            if manual:
                self.report(tr("Enable automation, sign in to one writable account and finish active work first."))
            return
        reason = waiting(config, frame.settings["archive_root"])
        if reason:
            self.report(reason)
            return
        self.due = monotonic() + 1800
        try:
            frame.store.verify()
            request = maintenance.audit_request(frame)
        except (ValueError, OSError) as error:
            self.report(str(error))
            return
        self.checking = True
        self.report(tr("Checking automatic backups…"))
        revision = frame.store.document["revision"]
        config = config.copy()
        download = frame.settings["download"].copy()
        conversion = deepcopy(frame.settings["conversion"])

        def completed(result):
            self.checking = False
            if (frame._closed or frame._moving or frame._maintenance or frame.queue.pending or
                    account != frame.library.active_account_id or frame.library.all_accounts or
                    config != frame.settings["background"] or revision != frame.store.document["revision"] or
                    download != frame.settings["download"] or conversion != frame.settings["conversion"] or
                    request["root"] != frame.settings["archive_root"]):
                self.due = monotonic() + 30
                self.status = tr("Waiting to check the active library again.")
                return
            if "problem" in result:
                self.report(result["problem"])
                return
            try:
                count = maintenance.complete(frame, result["rows"], automatic=True)
                self.report(tr("Automatic backup queued {0} books.", count) if count else tr("Automatic backup checked. No jobs needed."))
            except (ValueError, OSError) as error:
                self.report(str(error))

        def check():
            wx.CallAfter(completed, maintenance.service.run(request))
        Thread(target=check, daemon=True, name=tr("Check automatic backups")).start()

    def close(self):
        self.monitor.close()
        if self.tray:
            self.tray.Destroy()


def speak(message):
    if LINUX:
        def read_progress():
            try:
                subprocess.run(["espeak-ng", "--stdin"], input=message, text=True, timeout=40)
            except (OSError, subprocess.SubprocessError):
                pass
        Thread(target=read_progress, daemon=True).start()
    elif os.name == "nt":
        def announce():
            try:
                executable = Path(os.environ["SystemRoot"]) / "System32/WindowsPowerShell/v1.0/powershell.exe"
                subprocess.run([str(executable), "-NoProfile", "-NonInteractive", "-Command",
                                "Add-Type -AssemblyName System.Speech; "
                                "(New-Object System.Speech.Synthesis.SpeechSynthesizer).Speak([Console]::ReadLine())"],
                               input=message + "\n", text=True, timeout=40, creationflags=subprocess.CREATE_NO_WINDOW)
            except (OSError, subprocess.SubprocessError):
                pass
        Thread(target=announce, daemon=True).start()
