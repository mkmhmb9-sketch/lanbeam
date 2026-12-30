"""Cross-platform system clipboard integration (zero external deps, full Unicode)."""

from __future__ import annotations

import ctypes
import shutil
import subprocess
import sys

_CF_UNICODETEXT = 13
_GMEM_MOVEABLE = 0x0002


def _copy_windows_win32(text: str) -> bool:
    """Copy UTF-16 Unicode text directly via Win32 Clipboard API (no CMD flash, full Vietnamese support)."""
    try:
        user32 = ctypes.windll.user32  # type: ignore[attr-defined]
        kernel32 = ctypes.windll.kernel32  # type: ignore[attr-defined]

        kernel32.GlobalAlloc.argtypes = [ctypes.c_uint, ctypes.c_size_t]
        kernel32.GlobalAlloc.restype = ctypes.c_void_p
        kernel32.GlobalLock.argtypes = [ctypes.c_void_p]
        kernel32.GlobalLock.restype = ctypes.c_void_p
        kernel32.GlobalUnlock.argtypes = [ctypes.c_void_p]
        kernel32.GlobalFree.argtypes = [ctypes.c_void_p]
        user32.OpenClipboard.argtypes = [ctypes.c_void_p]
        user32.SetClipboardData.argtypes = [ctypes.c_uint, ctypes.c_void_p]
        user32.SetClipboardData.restype = ctypes.c_void_p

        encoded = (text + "\x00").encode("utf-16-le")
        if not user32.OpenClipboard(None):
            return False
        h_mem = None
        try:
            user32.EmptyClipboard()
            h_mem = kernel32.GlobalAlloc(_GMEM_MOVEABLE, len(encoded))
            if not h_mem:
                return False
            ptr = kernel32.GlobalLock(h_mem)
            if not ptr:
                kernel32.GlobalFree(h_mem)
                return False
            try:
                ctypes.memmove(ptr, encoded, len(encoded))
            finally:
                kernel32.GlobalUnlock(h_mem)
            if not user32.SetClipboardData(_CF_UNICODETEXT, h_mem):
                kernel32.GlobalFree(h_mem)
                return False
            # Ownership of h_mem transfers to Windows on success
            return True
        finally:
            user32.CloseClipboard()
    except Exception:
        return False


def copy_to_system_clipboard(text: str) -> bool:
    """Copy `text` to the host OS clipboard if a native utility/API is available."""
    if not text:
        return False

    if sys.platform.startswith("win"):
        if _copy_windows_win32(text):
            return True
        # Fallback to clip.exe using UTF-16LE with BOM and CREATE_NO_WINDOW
        if shutil.which("clip"):
            try:
                kwargs: dict[str, object] = {
                    "input": b"\xff\xfe" + text.encode("utf-16-le"),
                    "stdout": subprocess.DEVNULL,
                    "stderr": subprocess.DEVNULL,
                    "timeout": 2,
                    "check": False,
                }
                if hasattr(subprocess, "CREATE_NO_WINDOW"):
                    kwargs["creationflags"] = subprocess.CREATE_NO_WINDOW  # type: ignore[attr-defined]
                proc = subprocess.run(["clip"], **kwargs)  # type: ignore[arg-type]
                return proc.returncode == 0
            except (OSError, subprocess.SubprocessError):
                return False
        return False

    commands: list[list[str]] = []
    if sys.platform == "darwin":
        commands.append(["pbcopy"])
    else:
        if shutil.which("wl-copy"):
            commands.append(["wl-copy"])
        if shutil.which("xsel"):
            commands.append(["xsel", "--clipboard", "--input"])
        if shutil.which("xclip"):
            commands.append(["xclip", "-selection", "clipboard"])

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
        except (OSError, subprocess.SubprocessError):
            continue
    return False
