# Credits and Licences

## Interface and runtime

The Linux interface uses Python, wxPython, wxGTK, PyGObject and Python-Markdown. The desktop keyring uses libsecret. Speech uses eSpeak NG.

## Audio and service components

DownAudible builds patched FFmpeg, LAME and zlib from source. The Audible helper uses the Python audible and audible-cli projects. The optional Widevine feature uses pywidevine. See [Widevine Stereo](help-13-widevine.md) for information on provisioning.

## Development tools

The Linux setup script uses uv to install the locked Audible helper dependencies.
