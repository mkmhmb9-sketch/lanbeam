"""Optional cross-platform system clipboard integration (zero external deps)."""

from __future__ import annotations

import shutil
import subprocess
import sys


def copy_to_system_clipboard(text: str) -> bool:
    """Copy `text` to the host OS clipboard if a native utility is available."""
    if not text:
        return False

    commands: list[list[str]] = []
    if sys.platform == "darwin":
        commands.append(["pbcopy"])
    elif sys.platform.startswith("win"):
        commands.append(["clip"])
    else:
        if shutil.which("wl-copy"):
            commands.append(["wl-copy"])
        if shutil.which("xclip"):
            commands.append(["xclip", "-selection", "clipboard"])
        if shutil.which("xsel"):
            commands.append(["xsel", "--clipboard", "--input"])

    for cmd in commands:
        if not shutil.which(cmd[0]):
            continue
        try:
            proc = subprocess.run(
                cmd,
                input=text.encode("utf-8"),
                stdout=subprocess.DEVNULL,
                stderr=subprocess.DEVNULL,
                timeout=2,
                check=False,
            )
            if proc.returncode == 0:
                return True
        except OSError:
            continue
    return False
