# Run DownAudible on Linux

DownAudible uses the same Python desktop client as the Windows app, with native wxGTK controls. Keep the whole checkout together. The following steps are for Ubuntu 24.04 with a graphical desktop.

## Install the dependencies

Install [uv](https://docs.astral.sh/uv/getting-started/installation/) for your user, then install the desktop and build packages.

```sh
sudo apt update
sudo apt install build-essential curl ca-certificates patch pkg-config xz-utils \
    python3-wxgtk4.0 python3-markdown python3-gi python3-pil python3-unidecode \
    gir1.2-secret-1 gnome-keyring xdg-utils espeak-ng pulseaudio-utils
```

Use an unlocked [Secret Service](https://gnome.pages.gitlab.gnome.org/libsecret/libsecret-python-examples.html) keyring such as GNOME Keyring for Audible sign-ins, saved licences and Audiobookshelf tokens. If your desktop already provides this service, keep using it. Local conversion of unprotected audio works without signing in.

## Build and start

From the repository root, run these commands as your normal desktop user.

```sh
Linux/downaudible --setup
Linux/downaudible
```

Setup downloads the locked helper dependencies and builds FFmpeg, FFprobe, LAME and zlib with the project’s patches. It needs internet access. Run setup again after updating the checkout. Use `DOWNAUDIBLE_BUILD_JOBS=2 Linux/downaudible --setup` to limit the number of compiler jobs on a smaller machine.

Use `Linux/downaudible --demo` to try the interface in a temporary profile. Press F1 for the offline manual. **Help > View Releases…** opens the project’s releases in your browser.

## Files and background tasks

DownAudible follows the [XDG base directory settings](https://specifications.freedesktop.org/basedir/latest/). By default, your profile lives in `~/.local/share/downaudible`, the helper and media tools live in `~/.cache/downaudible`, and audiobooks go to `~/Documents/Audiobooks`. Run setup again if the helper or tools are cleared from the cache.

**Settings > General > Start DownAudible at login** writes a [desktop autostart entry](https://specifications.freedesktop.org/autostart/latest/) in `~/.config/autostart`. Turn it off before moving the checkout and enable it again afterwards. Tray controls depend on your desktop’s support for a wxGTK tray icon. Launch DownAudible again to reopen a hidden window. Scheduled tasks run while the app is open.

## Offline verification

After setup, run the following in a desktop session. The smoke test uses synthetic audio and a temporary profile. The unit suite also uses a system FFmpeg installation for generating test fixtures when available.

```sh
export DOWNAUDIBLE_FFMPEG="${XDG_CACHE_HOME:-$HOME/.cache}/downaudible/Media/ffmpeg"
export DOWNAUDIBLE_FFPROBE="${XDG_CACHE_HOME:-$HOME/.cache}/downaudible/Media/ffprobe"
PYTHONPATH=Windows python3 -m unittest discover -s Windows/tests -v
Linux/downaudible --smoke-test "$(mktemp -d)/smoke.json"
```
