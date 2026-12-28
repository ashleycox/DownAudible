# Credits and Licences

## DownAudible

DownAudible is developed by Ashley Cox and is free software under the GNU Affero General Public License, version 3. Choose **Help > About DownAudible** for the installed version.

![Help menu with DownAudible Help, Keyboard Shortcuts, Settings Reference and setup commands.](images/help-menu.png)

[DownAudible licence](https://github.com/ashleycox/DownAudible/blob/main/LICENSE)

- [DownAudible source and issues](https://github.com/ashleycox/DownAudible)
- [Ashley Cox](https://ashleycox.co.uk)

## Software updates

Check your version in **Help > About DownAudible** before [checking for updates](help-01-getting-started.md#software-updates). The General page in **File > Settings…** contains the update controls.

![General settings showing the app language and update controls.](images/settings-general.png)

## Interface and runtime

The Windows app uses [Python](https://www.python.org/), [wxPython](https://wxpython.org/), [wxWidgets](https://www.wxwidgets.org/), and [Python-Markdown](https://python-markdown.github.io/) to render the offline manual. The installer uses [NSIS](https://nsis.sourceforge.io/).

## Audio and conversion

DownAudible uses FFmpeg 8.1.2 tools to inspect and convert audio. The build includes `ffmpeg` and `ffprobe` under the GNU Lesser General Public License, version 2.1 or later.

[FFmpeg 8.1.2 source](https://github.com/FFmpeg/FFmpeg/tree/n8.1.2)

[FFmpeg 8.1.2 licence](https://github.com/FFmpeg/FFmpeg/blob/n8.1.2/COPYING.LGPLv2.1)

The bundled FFmpeg build links LAME 4.0 for MP3 encoding. The app includes the LAME licence text for version 2 of the GNU Library General Public License. FFmpeg also uses [zlib](https://zlib.net/).

[LAME 4.0 source release](https://sourceforge.net/projects/lame/files/lame/4.0/)

[LAME 4.0 licence](https://svn.code.sf.net/p/lame/svn/tags/RELEASE__4_0/COPYING)

[zlib project](https://www.zlib.net/)

[zlib licence](https://www.zlib.net/zlib_license.html)

[DownAudible media build script](https://github.com/ashleycox/DownAudible/blob/main/Windows/packaging/prepare-media.sh)

## Audible helper

The Audible helper uses mkb79’s Audible library to communicate with Audible and Audible CLI’s library, catalogue and configuration code to work with your books and profiles. Both are licensed under the GNU Affero General Public License, version 3.

[Audible library source](https://github.com/mkb79/Audible)

[Audible 0.13.1 licence](https://github.com/mkb79/Audible/blob/v0.13.1/LICENSE)

[Audible CLI source](https://github.com/mkb79/audible-cli)

[Audible CLI 0.6.0 licence](https://github.com/mkb79/audible-cli/blob/v0.6.0/LICENSE)

The optional Widevine stereo download feature uses pywidevine, which is licensed under the GNU General Public License, version 3.

Michael Bucari maintains the [CDM provisioning service](https://github.com/mkb79/audible-cli/issues/155#issuecomment-2788239962) used when you enable Widevine stereo for an account. See [Widevine Stereo](help-13-widevine.md) for details of the provider and the information shared.

[pywidevine source and licence](https://github.com/devine-dl/pywidevine/tree/v1.9.0)

The helper runs on Python 3.13, sends requests with HTTPX and parses HTML with Beautiful Soup. The dependency lock lists the versions of its direct and transitive Python packages.

[CPython 3.13 source](https://github.com/python/cpython/tree/3.13)

[Python 3.13 licences](https://docs.python.org/3.13/license.html)

[HTTPX source](https://github.com/encode/httpx)

[HTTPX BSD 3-Clause licence](https://github.com/encode/httpx/blob/0.28.1/LICENSE.md)

[Beautiful Soup project and MIT licence](https://www.crummy.com/software/BeautifulSoup/)

[DownAudible helper dependency lock](https://github.com/ashleycox/DownAudible/blob/main/Scripts/Audible/uv.lock)

## Development tools

The Windows media tools and launcher use [LLVM-MinGW](https://github.com/mstorsjo/llvm-mingw). [uv](https://docs.astral.sh/uv/) installs the locked helper dependencies for the target architecture.

## Workflow references

Libation and AAX Audio Converter informed DownAudible’s download and conversion workflow. Both projects publish their source under the GNU General Public License, version 3.

[Libation source](https://github.com/rmcrackan/Libation)

[Libation licence](https://github.com/rmcrackan/Libation/blob/master/LICENSE)

[AAX Audio Converter source](https://github.com/audiamus/AaxAudioConverter)

[AAX Audio Converter licence](https://github.com/audiamus/AaxAudioConverter/blob/master/LICENSE)

## Keyboard shortcuts

Press **F1** to open the manual. Use **Tab** or **Shift+Tab** to reach a link and **Enter** to open it. The manual and screenshots work offline. Source and licence links open external websites.

[See all keyboard shortcuts](help-10-keyboard-shortcuts.md)

## Support DownAudible

If you like DownAudible and you’d like to support my work, you can [make a donation](https://www.paypal.com/donate/?hosted_button_id=WMLX4PLED9PRE). There’s no pressure or hard sell. DownAudible is and always will be free.
