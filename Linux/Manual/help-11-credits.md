# Credits and Licences

## Interface and runtime

The Linux interface uses [Python](https://www.python.org/), [wxPython](https://wxpython.org/) and [wxGTK](https://www.wxwidgets.org/). [Python-Markdown](https://python-markdown.github.io/) renders the offline manual. [PyGObject](https://pygobject.gnome.org/) and [libsecret](https://gnome.pages.gitlab.gnome.org/libsecret/) provide access to the desktop keyring. [eSpeak NG](https://github.com/espeak-ng/espeak-ng) provides speech.

## Development tools

The Linux setup script uses [uv](https://docs.astral.sh/uv/) to install the locked Audible helper dependencies. It builds the media tools from pinned sources using the compiler and build tools listed in [Linux/BUILD.md](https://github.com/ashleycox/DownAudible/blob/main/Linux/BUILD.md).
