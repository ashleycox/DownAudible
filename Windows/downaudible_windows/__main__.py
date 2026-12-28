import argparse
import os
import tempfile
from pathlib import Path

from . import localization
from .state import app_data


def arguments():
    parser = argparse.ArgumentParser(description="DownAudible")
    parser.add_argument("--login", action="store_true", help=argparse.SUPPRESS)
    parser.add_argument("--demo", action="store_true", help="Use synthetic data in an isolated profile.")
    parser.add_argument("--data-dir", type=Path, help="Use an alternate profile directory.")
    parser.add_argument("--capture-help", type=Path, help="Capture the manual using synthetic data.")
    parser.add_argument("--smoke-test", type=Path, help="Write a local synthetic verification report.")
    return parser.parse_args()


if __name__ == "__main__":
    if os.name == "nt":
        import ctypes

        # The launcher and the Python GUI run in separate Windows processes.
        set_dpi_awareness = getattr(ctypes.windll.user32, "SetProcessDpiAwarenessContext", None)
        if set_dpi_awareness is not None:
            per_monitor_v2 = ctypes.c_void_p(-4)
            set_dpi_awareness(per_monitor_v2)

    args = arguments()
    demo = args.demo or args.capture_help is not None or args.smoke_test is not None
    if args.data_dir is not None:
        data = args.data_dir.resolve()
    elif demo:
        data = Path(tempfile.mkdtemp(prefix="DownAudible-Demo-"))
    else:
        data = app_data()
    # Several menus and choices are created at module load time.
    localization.configure("en-US" if args.capture_help or args.smoke_test else localization.preference(data))
    from .app import main

    main(args, data, demo)
