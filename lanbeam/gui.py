"""Native cross-platform Desktop GUI App for LanBeam (Tkinter, zero external deps)."""

from __future__ import annotations

import ctypes
import os
import subprocess
import sys
import threading
import webbrowser
from pathlib import Path
from typing import Any, Callable

from . import __app_name__, __version__
from .cli import _default_storage_dir
from .network import NetworkAddress, find_available_port, get_host_display_name, list_lan_addresses
from .qrcode_gen import generate_qr
from .security import format_bytes, generate_pin
from .server import LanBeamServer, ServerConfig
from .store import ShareStore

THEMES: dict[str, dict[str, str]] = {
    "light": {
        "canvas": "#F6F6F3",
        "card": "#FFFFFF",
        "subtle": "#EFEFEB",
        "hover": "#E6E6DF",
        "border": "#E4E4DD",
        "ink": "#16171A",
        "muted": "#62646D",
        "accent": "#2155CD",
        "accent_hover": "#1A45A8",
        "success_bg": "#E9F7EF",
        "success_fg": "#15803D",
        "danger_bg": "#FDECEC",
        "danger_fg": "#C92A2A",
        "row_alt": "#FAFAF8",
        "input_bg": "#FFFFFF",
    },
    "dark": {
        "canvas": "#111215",
        "card": "#191B20",
        "subtle": "#22252C",
        "hover": "#2B2F38",
        "border": "#2A2D36",
        "ink": "#EEF0F4",
        "muted": "#9299A8",
        "accent": "#5B8DEF",
        "accent_hover": "#73A0F4",
        "success_bg": "#122B22",
        "success_fg": "#34D399",
        "danger_bg": "#2D1719",
        "danger_fg": "#E05252",
        "row_alt": "#1D2026",
        "input_bg": "#14161A",
    },
}

STRINGS: dict[str, dict[str, str]] = {
    "vi": {
        "running": "● Đang phát Wi-Fi",
        "stopped": "○ Đã dừng",
        "stop_btn": "Dừng phát",
        "start_btn": "Bắt đầu phát",
        "open_web": "Mở Web UI",
        "qr_title": "Quét mã QR từ điện thoại",
        "qr_sub": "Mở camera hoặc app LanBeam Mobile (cùng Wi-Fi)",
        "copy": "Chép",
        "adapter": "Card mạng:",
        "settings": "Cài đặt phiên chia sẻ",
        "save_dir": "Thư mục nhận tệp:",
        "choose": "Chọn",
        "open": "Mở",
        "pin_lock": "Khóa mã PIN:",
        "regen": "Đổi",
        "read_only": "Chế độ chỉ đọc (chỉ tải xuống)",
        "auto_clip": "Tự chép văn bản mới vào Clipboard",
        "files_title": "Tệp đang chia sẻ & đã nhận",
        "add_files": "+ Tệp (Ctrl+O)",
        "add_folder": "+ Thư mục",
        "delete": "Xóa",
        "search_ph": "Tìm tên tệp...",
        "col_name": "Tên tệp (nhấp đúp để mở)",
        "col_size": "Dung lượng",
        "col_sender": "Thiết bị gửi",
        "text_title": "Văn bản & Liên kết tức thì",
        "send_text": "Gửi",
        "send_clip": "Gửi Clipboard",
        "copy_sel": "Sao chép dòng chọn",
        "text_hint": "Nhấp đúp để sao chép • Ctrl+O chọn tệp • F5 làm mới",
        "ctx_open": "Mở tệp",
        "ctx_reveal": "Mở thư mục chứa tệp",
        "ctx_copy_name": "Sao chép tên tệp",
        "ctx_delete": "Xóa khỏi danh sách",
        "copied_url": "Đã sao chép địa chỉ LAN:",
        "copied_text": "Đã sao chép văn bản vào clipboard!",
        "clip_empty": "Clipboard hiện đang trống.",
        "files_added": "Đã thêm {n} tệp vào phiên chia sẻ.",
        "new_file_toast": "Tệp mới từ thiết bị khác:",
        "new_text_toast": "Văn bản mới đã đồng bộ!",
        "clear_texts": "Xóa hết",
        "clear_texts_confirm": "Xóa toàn bộ lịch sử văn bản đã chia sẻ?",
        "delete_confirm_one": "Xóa tệp '{name}' khỏi phiên chia sẻ? (Tệp tải lên trong thư mục lưu sẽ bị xóa khỏi ổ cứng.)",
        "delete_confirm_many": "Xóa {n} tệp đã chọn khỏi phiên chia sẻ? (Tệp tải lên trong thư mục lưu sẽ bị xóa khỏi ổ cứng.)",
        "settings_saved": "Đã áp dụng cài đặt mới (giữ nguyên tệp & văn bản).",
        "help_title": "Trợ giúp kết nối Wi-Fi & Tường lửa",
        "help_body": (
            "1. Đảm bảo máy tính và điện thoại kết nối CÙNG một mạng Wi-Fi.\n"
            "2. Nếu điện thoại không mở được địa chỉ LAN:\n"
            "   • Windows: Mở Windows Security → Firewall & network protection → Allow an app through firewall → Tích chọn LanBeam (Private).\n"
            "   • Linux (UFW): Chạy lệnh `sudo ufw allow 8765/tcp` và `sudo ufw allow 45876/udp`.\n"
            "3. Nếu máy tính có nhiều card mạng (VPN / Docker / VirtualBox), hãy chọn đúng IP Wi-Fi ở mục Card mạng."
        ),
        "stats_fmt": "{files} tệp · {size} · {peers} thiết bị đang kết nối",
    },
    "en": {
        "running": "● Broadcasting Wi-Fi",
        "stopped": "○ Stopped",
        "stop_btn": "Stop",
        "start_btn": "Start",
        "open_web": "Open Web UI",
        "qr_title": "Scan QR from Phone",
        "qr_sub": "Use camera or LanBeam Mobile app (same Wi-Fi)",
        "copy": "Copy",
        "adapter": "Adapter:",
        "settings": "Session Settings",
        "save_dir": "Download folder:",
        "choose": "Browse",
        "open": "Open",
        "pin_lock": "PIN Lock:",
        "regen": "New",
        "read_only": "Read-only mode (downloads only)",
        "auto_clip": "Auto-copy incoming text to clipboard",
        "files_title": "Shared & Received Files",
        "add_files": "+ Files (Ctrl+O)",
        "add_folder": "+ Folder",
        "delete": "Remove",
        "search_ph": "Filter files...",
        "col_name": "Filename (double-click to open)",
        "col_size": "Size",
        "col_sender": "Sender",
        "text_title": "Quick Text & Clipboard",
        "send_text": "Send",
        "send_clip": "Beam Clipboard",
        "copy_sel": "Copy Selected",
        "text_hint": "Double-click to copy • Ctrl+O add files • F5 refresh",
        "ctx_open": "Open file",
        "ctx_reveal": "Open containing folder",
        "ctx_copy_name": "Copy filename",
        "ctx_delete": "Remove from list",
        "copied_url": "Copied LAN URL:",
        "copied_text": "Copied snippet to clipboard!",
        "clip_empty": "Clipboard is currently empty.",
        "files_added": "Added {n} file(s) to share session.",
        "new_file_toast": "New file received:",
        "new_text_toast": "New text synced!",
        "clear_texts": "Clear All",
        "clear_texts_confirm": "Clear all shared text snippets?",
        "delete_confirm_one": "Remove '{name}' from this session? (Uploaded files in the save folder will be deleted from disk.)",
        "delete_confirm_many": "Remove {n} selected files from this session? (Uploaded files in the save folder will be deleted from disk.)",
        "settings_saved": "Updated settings live (files & text preserved).",
        "help_title": "Wi-Fi & Firewall Help",
        "help_body": (
            "1. Make sure your computer and phone are on the SAME Wi-Fi network.\n"
            "2. If your phone cannot reach the LAN URL:\n"
            "   • Windows: Open Windows Security → Firewall → Allow an app → Enable LanBeam (Private).\n"
            "   • Linux (UFW): Run `sudo ufw allow 8765/tcp` and `sudo ufw allow 45876/udp`.\n"
            "3. If your PC has VPN/Docker/VM adapters, pick your Wi-Fi IP under Adapter."
        ),
        "stats_fmt": "{files} files · {size} · {peers} connected peer(s)",
    },
}


def _enable_hidpi() -> None:
    """Enable sharp HiDPI text & QR rendering on Windows 10/11 displays."""
    if sys.platform.startswith("win"):
        try:
            ctypes.windll.shcore.SetProcessDpiAwareness(1)  # type: ignore[attr-defined]
        except Exception:
            try:
                ctypes.windll.user32.SetProcessDPIAware()  # type: ignore[attr-defined]
            except Exception:
                pass


def open_path_in_os(path: Path) -> None:
    """Open a file or folder in the native OS file manager / default application."""
    target = str(path.resolve())
    if sys.platform.startswith("win"):
        os.startfile(target)  # type: ignore[attr-defined]
    elif sys.platform == "darwin":
        subprocess.Popen(["open", target], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    else:
        subprocess.Popen(["xdg-open", target], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)


class DesktopController:
    """Headless lifecycle controller backing the LanBeam Desktop GUI."""

    def __init__(
        self,
        storage_dir: Path | None = None,
        port: int = 8765,
        on_event: Callable[[str, dict[str, Any]], None] | None = None,
    ) -> None:
        self.storage_dir = (storage_dir or _default_storage_dir()).expanduser().resolve()
        self.preferred_port = port
        self.on_event = on_event
        self.server: LanBeamServer | None = None
        self.store: ShareStore | None = None
        self._thread: threading.Thread | None = None
        self._lock = threading.RLock()

    @property
    def is_running(self) -> bool:
        with self._lock:
            return self.server is not None

    def start(
        self,
        storage_dir: Path | None = None,
        port: int | None = None,
        pin: str | None = None,
        read_only: bool = False,
        auto_clipboard: bool = True,
    ) -> LanBeamServer:
        with self._lock:
            if self.server is not None:
                self.stop()

            if storage_dir is not None:
                self.storage_dir = storage_dir.expanduser().resolve()
            if port is not None:
                self.preferred_port = port

            bound_port = find_available_port(preferred_port=self.preferred_port, host="0.0.0.0")
            store = ShareStore(storage_dir=self.storage_dir)
            if self.on_event is not None:
                store.add_listener(self.on_event)

            config = ServerConfig(
                host="0.0.0.0",
                port=bound_port,
                storage_dir=self.storage_dir,
                pin=pin,
                embed_pin_in_qr=True,
                read_only=read_only,
                auto_clipboard=auto_clipboard,
                host_name=get_host_display_name(),
            )
            server = LanBeamServer(config=config, store=store)
            thread = threading.Thread(
                target=server.serve_forever,
                kwargs={"poll_interval": 0.25},
                daemon=True,
                name="lanbeam-desktop-server",
            )
            thread.start()

            self.store = store
            self.server = server
            self._thread = thread
            return server

    def stop(self) -> None:
        with self._lock:
            server = self.server
            store = self.store
            thread = self._thread
            self.server = None
            self.store = None
            self._thread = None

        if store is not None and self.on_event is not None:
            store.remove_listener(self.on_event)
        if server is not None:
            server.shutdown()
            server.server_close()
        if thread is not None and thread.is_alive():
            thread.join(timeout=2.0)

    def update_settings(
        self,
        *,
        storage_dir: Path | None = None,
        pin: str | None = None,
        update_pin: bool = False,
        read_only: bool | None = None,
        auto_clipboard: bool | None = None,
    ) -> bool:
        """Update server settings live in-place without losing shared files or text history.

        Returns True if any setting actually changed.
        """
        with self._lock:
            changed = False
            if self.server is None or self.store is None:
                if storage_dir is not None:
                    resolved = storage_dir.expanduser().resolve()
                    if resolved != self.storage_dir:
                        self.storage_dir = resolved
                        changed = True
                return changed

            if update_pin:
                clean_pin = pin.strip() if pin else None
                if clean_pin != self.server.auth.pin:
                    changed = True
            if read_only is not None and read_only != self.server.config.read_only:
                changed = True
            if auto_clipboard is not None and auto_clipboard != self.server.config.auto_clipboard:
                changed = True

            self.server.update_settings(
                pin=pin,
                update_pin=update_pin,
                read_only=read_only,
                auto_clipboard=auto_clipboard,
            )
            if storage_dir is not None:
                resolved = storage_dir.expanduser().resolve()
                if resolved != self.storage_dir:
                    self.storage_dir = resolved
                    self.server.config.storage_dir = resolved
                    self.store.set_storage_dir(resolved)
                    changed = True
            return changed

    def clear_texts(self) -> int:
        if self.store is None:
            return 0
        return self.store.clear_texts()

    def share_paths(self, paths: list[Path]) -> int:
        if self.store is None:
            return 0
        count = 0
        sender = self.server.host_name if self.server else get_host_display_name()
        for p in paths:
            added = self.store.register_external_path(p, sender=sender)
            count += len(added)
        return count

    def send_text(self, content: str) -> None:
        if self.store is None:
            return
        sender = self.server.host_name if self.server else get_host_display_name()
        self.store.add_text(content, sender=sender)


class LanBeamDesktopApp:
    """Polished Tkinter Desktop Window with HiDPI, Light/Dark themes, VI/EN, and live sync."""

    def __init__(self, initial_paths: list[Path] | None = None) -> None:
        _enable_hidpi()
        import tkinter as tk
        from tkinter import filedialog, messagebox, ttk

        self.tk = tk
        self.ttk = ttk
        self.filedialog = filedialog
        self.messagebox = messagebox

        self.theme_name = "light"
        self.lang = "vi"
        self._font_family = "SF Pro Text" if sys.platform == "darwin" else ("Segoe UI" if sys.platform.startswith("win") else "DejaVu Sans")
        self._mono_family = "Menlo" if sys.platform == "darwin" else ("Consolas" if sys.platform.startswith("win") else "DejaVu Sans Mono")

        self.root = tk.Tk()
        self.root.title(f"{__app_name__} Desktop v{__version__} — Wi-Fi AirDrop")
        self.root.geometry("1040x700")
        self.root.minsize(860, 580)
        self._header_logo_img: Any = None
        try:
            from .server import STATIC_DIR

            icon_png = STATIC_DIR / "icon-192.png"
            if icon_png.is_file():
                self._window_icon = tk.PhotoImage(file=str(icon_png))
                self.root.iconphoto(True, self._window_icon)
            header_png = STATIC_DIR / "icon-36.png"
            if header_png.is_file():
                self._header_logo_img = tk.PhotoImage(file=str(header_png))
        except Exception:
            pass

        self.controller = DesktopController(on_event=self._on_store_event)
        self.addresses: list[NetworkAddress] = list_lan_addresses()
        self._file_id_map: dict[str, dict[str, Any]] = {}
        self._text_id_list: list[dict[str, Any]] = []
        self._toast_timer: str | None = None
        self._files_refresh_job: str | None = None
        self._texts_refresh_job: str | None = None
        self._stats_refresh_job: str | None = None
        self._search_is_placeholder = True

        # Reactive Tk variables
        self.var_ip = tk.StringVar(value=self.addresses[0].ip if self.addresses else "127.0.0.1")
        self.var_dir = tk.StringVar(value=str(self.controller.storage_dir))
        self.var_url = tk.StringVar(value="—")
        self.var_status = tk.StringVar(value="")
        self.var_stats = tk.StringVar(value="")
        self.var_toast = tk.StringVar(value="")
        self.var_search = tk.StringVar(value="")
        self.var_pin_enabled = tk.BooleanVar(value=False)
        self.var_pin_value = tk.StringVar(value=generate_pin(4))
        self.var_read_only = tk.BooleanVar(value=False)
        self.var_auto_clip = tk.BooleanVar(value=True)

        self.var_search.trace_add("write", lambda *_: self._schedule_files_refresh(delay_ms=60))

        self._build_layout()
        self._apply_theme()
        self._apply_language()
        self._bind_shortcuts()
        self.root.protocol("WM_DELETE_WINDOW", self._on_close)

        self._start_or_restart_server()
        if initial_paths:
            self._share_paths_async(initial_paths)

    @property
    def _t(self) -> dict[str, str]:
        return STRINGS[self.lang]

    @property
    def _c(self) -> dict[str, str]:
        return THEMES[self.theme_name]

    def _tr(self, key: str, **kwargs: object) -> str:
        text = self._t.get(key, key)
        return text.format(**kwargs) if kwargs else text

    def _make_card(self, parent: Any) -> tuple[Any, Any]:
        outer = self.tk.Frame(parent, bd=0, padx=1, pady=1)
        inner = self.tk.Frame(outer, padx=15, pady=13)
        inner.pack(fill="both", expand=True)
        self._card_borders.append(outer)
        self._card_surfaces.append(inner)
        return outer, inner

    def _build_layout(self) -> None:
        tk = self.tk
        ttk = self.ttk

        self._canvas_frames: list[Any] = []
        self._card_borders: list[Any] = []
        self._card_surfaces: list[Any] = []
        self._subtle_frames: list[Any] = []
        self._entries: list[Any] = []
        self._card_labels: list[tuple[Any, str]] = []  # (widget, 'ink'|'muted')

        # --- Top Header Bar ---
        self.header_border = tk.Frame(self.root, bd=0, pady=1)
        self.header_border.pack(fill="x", side="top")
        self._card_borders.append(self.header_border)

        self.header_inner = tk.Frame(self.header_border, padx=20, pady=12)
        self.header_inner.pack(fill="x")
        self._card_surfaces.append(self.header_inner)

        left_hdr = tk.Frame(self.header_inner)
        left_hdr.pack(side="left")
        self._card_surfaces.append(left_hdr)

        self.logo_canvas = tk.Canvas(left_hdr, width=36, height=36, bd=0, highlightthickness=0)
        self.logo_canvas.pack(side="left", padx=(0, 12))

        title_col = tk.Frame(left_hdr)
        title_col.pack(side="left")
        self._card_surfaces.append(title_col)

        self.lbl_app_title = tk.Label(
            title_col,
            text=f"{__app_name__} Desktop",
            font=(self._font_family, 13, "bold"),
        )
        self.lbl_app_title.pack(anchor="w")
        self._card_labels.append((self.lbl_app_title, "ink"))

        self.lbl_stats = tk.Label(
            title_col,
            textvariable=self.var_stats,
            font=(self._font_family, 9),
        )
        self.lbl_stats.pack(anchor="w")
        self._card_labels.append((self.lbl_stats, "muted"))

        ctrl_col = tk.Frame(self.header_inner)
        ctrl_col.pack(side="right")
        self._card_surfaces.append(ctrl_col)

        self.lbl_status = tk.Label(
            ctrl_col,
            textvariable=self.var_status,
            font=(self._font_family, 9, "bold"),
            padx=11,
            pady=5,
        )
        self.lbl_status.pack(side="left", padx=(0, 10))

        self.btn_toggle_server = ttk.Button(ctrl_col, style="Secondary.TButton", command=self._toggle_server)
        self.btn_toggle_server.pack(side="left", padx=(0, 6))

        self.btn_open_web = ttk.Button(ctrl_col, style="Primary.TButton", command=self._open_in_browser)
        self.btn_open_web.pack(side="left", padx=(0, 6))

        self.btn_lang = ttk.Button(ctrl_col, text="VI", width=4, style="Secondary.TButton", command=self._toggle_language)
        self.btn_lang.pack(side="left", padx=(0, 6))

        self.btn_theme = ttk.Button(ctrl_col, text="☾", width=3, style="Secondary.TButton", command=self._toggle_theme)
        self.btn_theme.pack(side="left", padx=(0, 6))

        self.btn_help = ttk.Button(ctrl_col, text="?", width=3, style="Secondary.TButton", command=self._show_help)
        self.btn_help.pack(side="left")

        # --- Main Two-Column Body ---
        self.body = tk.Frame(self.root, padx=18, pady=16)
        self.body.pack(fill="both", expand=True)
        self._canvas_frames.append(self.body)
        self.body.columnconfigure(0, weight=0, minsize=324)
        self.body.columnconfigure(1, weight=1)
        self.body.rowconfigure(0, weight=1)

        # LEFT COLUMN
        left = tk.Frame(self.body)
        left.grid(row=0, column=0, sticky="nsew", padx=(0, 16))
        self._canvas_frames.append(left)

        # QR Card
        qr_outer, qr_card = self._make_card(left)
        qr_outer.pack(fill="x", pady=(0, 14))

        self.lbl_qr_title = tk.Label(qr_card, font=(self._font_family, 11, "bold"))
        self.lbl_qr_title.pack(anchor="w")
        self._card_labels.append((self.lbl_qr_title, "ink"))

        self.lbl_qr_sub = tk.Label(qr_card, font=(self._font_family, 9))
        self.lbl_qr_sub.pack(anchor="w", pady=(2, 10))
        self._card_labels.append((self.lbl_qr_sub, "muted"))

        self.qr_canvas = tk.Canvas(qr_card, width=212, height=212, bg="#FFFFFF", highlightthickness=1)
        self.qr_canvas.pack(pady=(0, 10))

        url_row = tk.Frame(qr_card, padx=10, pady=6)
        url_row.pack(fill="x", pady=(0, 8))
        self._subtle_frames.append(url_row)

        self.lbl_url = tk.Label(url_row, textvariable=self.var_url, font=(self._mono_family, 9, "bold"))
        self.lbl_url.pack(side="left")
        self._url_label = self.lbl_url

        self.btn_copy_url = ttk.Button(url_row, style="Secondary.TButton", command=self._copy_url)
        self.btn_copy_url.pack(side="right")

        ip_row = tk.Frame(qr_card)
        ip_row.pack(fill="x", pady=(2, 0))
        self._card_surfaces.append(ip_row)
        self.lbl_adapter = tk.Label(ip_row, font=(self._font_family, 9))
        self.lbl_adapter.pack(side="left", padx=(0, 6))
        self._card_labels.append((self.lbl_adapter, "muted"))

        self.ip_combo = ttk.Combobox(
            ip_row,
            textvariable=self.var_ip,
            values=[f"{a.ip} ({a.interface})" for a in self.addresses],
            state="readonly",
            width=18,
        )
        if self.addresses:
            self.var_ip.set(f"{self.addresses[0].ip} ({self.addresses[0].interface})")
        self.ip_combo.pack(side="left", fill="x", expand=True, padx=(0, 4))
        self.ip_combo.bind("<<ComboboxSelected>>", lambda _e: self._update_qr_display())

        self.btn_refresh_ip = ttk.Button(
            ip_row,
            text="↻",
            width=3,
            style="Secondary.TButton",
            command=self._refresh_network_interfaces,
        )
        self.btn_refresh_ip.pack(side="right")

        # Settings Card
        cfg_outer, cfg_card = self._make_card(left)
        cfg_outer.pack(fill="both", expand=True)

        self.lbl_settings = tk.Label(cfg_card, font=(self._font_family, 11, "bold"))
        self.lbl_settings.pack(anchor="w", pady=(0, 8))
        self._card_labels.append((self.lbl_settings, "ink"))

        self.lbl_save_dir = tk.Label(cfg_card, font=(self._font_family, 9))
        self.lbl_save_dir.pack(anchor="w")
        self._card_labels.append((self.lbl_save_dir, "muted"))

        dir_entry_row = tk.Frame(cfg_card)
        dir_entry_row.pack(fill="x", pady=(4, 10))
        self._card_surfaces.append(dir_entry_row)

        self.ent_dir = tk.Entry(dir_entry_row, textvariable=self.var_dir, state="readonly", font=(self._font_family, 8), relief="solid", bd=1)
        self.ent_dir.pack(side="left", fill="x", expand=True, padx=(0, 4), ipady=3)
        self._entries.append(self.ent_dir)

        self.btn_choose_dir = ttk.Button(dir_entry_row, style="Secondary.TButton", command=self._choose_dir)
        self.btn_choose_dir.pack(side="left", padx=(0, 4))

        self.btn_open_dir = ttk.Button(dir_entry_row, style="Secondary.TButton", command=self._open_save_dir)
        self.btn_open_dir.pack(side="left")

        pin_row = tk.Frame(cfg_card)
        pin_row.pack(fill="x", pady=(2, 6))
        self._card_surfaces.append(pin_row)

        self.chk_pin = ttk.Checkbutton(
            pin_row,
            variable=self.var_pin_enabled,
            style="Card.TCheckbutton",
            command=self._apply_live_settings,
        )
        self.chk_pin.pack(side="left")

        self.ent_pin = tk.Entry(pin_row, textvariable=self.var_pin_value, width=7, font=(self._mono_family, 10, "bold"), justify="center", relief="solid", bd=1)
        self.ent_pin.pack(side="left", padx=(6, 4), ipady=2)
        self.ent_pin.bind("<Return>", lambda _e: self._apply_live_settings())
        self.ent_pin.bind("<FocusOut>", lambda _e: self._apply_live_settings())
        self._entries.append(self.ent_pin)

        self.btn_regen_pin = ttk.Button(pin_row, style="Secondary.TButton", command=self._regen_pin)
        self.btn_regen_pin.pack(side="left")

        self.chk_ro = ttk.Checkbutton(
            cfg_card,
            variable=self.var_read_only,
            style="Card.TCheckbutton",
            command=self._apply_live_settings,
        )
        self.chk_ro.pack(anchor="w", pady=3)

        self.chk_clip = ttk.Checkbutton(
            cfg_card,
            variable=self.var_auto_clip,
            style="Card.TCheckbutton",
            command=self._apply_live_settings,
        )
        self.chk_clip.pack(anchor="w", pady=3)

        # RIGHT COLUMN
        right = tk.Frame(self.body)
        right.grid(row=0, column=1, sticky="nsew")
        self._canvas_frames.append(right)
        right.rowconfigure(0, weight=3)
        right.rowconfigure(1, weight=2)
        right.columnconfigure(0, weight=1)

        # Files Card
        files_outer, files_card = self._make_card(right)
        files_outer.grid(row=0, column=0, sticky="nsew", pady=(0, 14))

        files_hdr = tk.Frame(files_card)
        files_hdr.pack(fill="x", pady=(0, 8))
        self._card_surfaces.append(files_hdr)

        self.lbl_files_title = tk.Label(files_hdr, font=(self._font_family, 11, "bold"))
        self.lbl_files_title.pack(side="left")
        self._card_labels.append((self.lbl_files_title, "ink"))

        file_btns = tk.Frame(files_hdr)
        file_btns.pack(side="right")
        self._card_surfaces.append(file_btns)

        self.btn_add_files = ttk.Button(file_btns, style="Primary.TButton", command=self._add_files)
        self.btn_add_files.pack(side="left", padx=(0, 6))

        self.btn_add_folder = ttk.Button(file_btns, style="Secondary.TButton", command=self._add_folder)
        self.btn_add_folder.pack(side="left", padx=(0, 6))

        self.btn_del_file = ttk.Button(file_btns, style="Secondary.TButton", command=self._delete_selected_file)
        self.btn_del_file.pack(side="left")

        # Search row
        search_row = tk.Frame(files_card)
        search_row.pack(fill="x", pady=(0, 8))
        self._card_surfaces.append(search_row)

        self.ent_search = tk.Entry(search_row, textvariable=self.var_search, font=(self._font_family, 9), relief="solid", bd=1)
        self.ent_search.pack(fill="x", ipady=4)
        self.ent_search.bind("<FocusIn>", self._on_search_focus_in)
        self.ent_search.bind("<FocusOut>", self._on_search_focus_out)
        self._entries.append(self.ent_search)

        tree_wrap = tk.Frame(files_card)
        tree_wrap.pack(fill="both", expand=True)
        self._card_surfaces.append(tree_wrap)

        self.file_tree = ttk.Treeview(tree_wrap, columns=("name", "size", "sender"), show="headings", selectmode="extended")
        self.file_tree.column("name", width=290, anchor="w")
        self.file_tree.column("size", width=95, anchor="e")
        self.file_tree.column("sender", width=165, anchor="w")

        tree_scroll = ttk.Scrollbar(tree_wrap, orient="vertical", command=self.file_tree.yview)
        self.file_tree.configure(yscrollcommand=tree_scroll.set)
        self.file_tree.pack(side="left", fill="both", expand=True)
        tree_scroll.pack(side="right", fill="y")
        self.file_tree.bind("<Double-1>", lambda _e: self._open_selected_file())
        self.file_tree.bind("<Button-3>", self._show_file_context_menu)
        self.file_tree.bind("<Button-2>", self._show_file_context_menu)
        self.file_tree.bind("<Control-Button-1>", self._show_file_context_menu)

        self.file_menu = tk.Menu(self.root, tearoff=0)

        # Quick Text Card
        text_outer, text_card = self._make_card(right)
        text_outer.grid(row=1, column=0, sticky="nsew")

        text_hdr = tk.Frame(text_card)
        text_hdr.pack(fill="x", pady=(0, 8))
        self._card_surfaces.append(text_hdr)

        self.lbl_text_title = tk.Label(text_hdr, font=(self._font_family, 11, "bold"))
        self.lbl_text_title.pack(side="left")
        self._card_labels.append((self.lbl_text_title, "ink"))

        self.btn_clear_texts = ttk.Button(text_hdr, style="Secondary.TButton", command=self._clear_texts)
        self.btn_clear_texts.pack(side="right")

        self.btn_send_clip = ttk.Button(text_hdr, style="Secondary.TButton", command=self._send_host_clipboard)
        self.btn_send_clip.pack(side="right", padx=(0, 6))

        composer = tk.Frame(text_card)
        composer.pack(fill="x", pady=(0, 8))
        self._card_surfaces.append(composer)

        self.text_entry = tk.Entry(composer, font=(self._font_family, 10), relief="solid", bd=1)
        self.text_entry.pack(side="left", fill="x", expand=True, ipady=5, padx=(0, 8))
        self.text_entry.bind("<Return>", lambda _e: self._send_text())
        self._entries.append(self.text_entry)

        self.btn_send_text = ttk.Button(composer, style="Primary.TButton", command=self._send_text)
        self.btn_send_text.pack(side="left")

        text_list_wrap = tk.Frame(text_card)
        text_list_wrap.pack(fill="both", expand=True)
        self._card_surfaces.append(text_list_wrap)

        self.text_listbox = tk.Listbox(
            text_list_wrap,
            font=(self._font_family, 9),
            activestyle="none",
            relief="solid",
            bd=1,
            highlightthickness=0,
        )
        text_scroll = ttk.Scrollbar(text_list_wrap, orient="vertical", command=self.text_listbox.yview)
        self.text_listbox.configure(yscrollcommand=text_scroll.set)
        self.text_listbox.pack(side="left", fill="both", expand=True)
        text_scroll.pack(side="right", fill="y")
        self.text_listbox.bind("<Double-1>", lambda _e: self._copy_selected_text())

        text_footer = tk.Frame(text_card)
        text_footer.pack(fill="x", pady=(7, 0))
        self._card_surfaces.append(text_footer)

        self.lbl_text_hint = tk.Label(text_footer, font=(self._font_family, 8))
        self.lbl_text_hint.pack(side="left")
        self._card_labels.append((self.lbl_text_hint, "muted"))

        self.btn_copy_text = ttk.Button(text_footer, style="Secondary.TButton", command=self._copy_selected_text)
        self.btn_copy_text.pack(side="right")

        # Bottom Toast / Status Footer
        self.footer_bar = tk.Frame(self.root, padx=20, pady=6)
        self.footer_bar.pack(fill="x", side="bottom")
        self._card_surfaces.append(self.footer_bar)

        self.lbl_toast = tk.Label(self.footer_bar, textvariable=self.var_toast, font=(self._font_family, 9))
        self.lbl_toast.pack(side="left")
        self._card_labels.append((self.lbl_toast, "muted"))

    def _draw_logo(self) -> None:
        c = self._c
        cv = self.logo_canvas
        cv.delete("all")
        cv.configure(bg=c["card"])
        if self._header_logo_img is not None:
            cv.create_image(18, 18, image=self._header_logo_img)
            return
        # Clean fallback if PNG asset is unavailable
        cv.create_rectangle(2, 2, 34, 34, fill="#2155CD", outline="#183D99", width=1)
        cv.create_line(11, 18, 25, 18, fill="#FFFFFF", width=2)
        cv.create_line(22, 15, 25, 18, 22, 21, fill="#FFFFFF", width=2)
        cv.create_line(25, 25, 11, 25, fill="#FFFFFF", width=2)
        cv.create_line(14, 22, 11, 25, 14, 28, fill="#FFFFFF", width=2)

    def _apply_theme(self) -> None:
        c = self._c
        style = self.ttk.Style(self.root)
        try:
            style.theme_use("clam")
        except Exception:
            pass

        self.root.configure(bg=c["canvas"])
        for f in self._canvas_frames:
            f.configure(bg=c["canvas"])
        for f in self._card_borders:
            f.configure(bg=c["border"])
        for f in self._card_surfaces:
            f.configure(bg=c["card"])
        for f in self._subtle_frames:
            f.configure(bg=c["subtle"])
        for lbl, role in self._card_labels:
            lbl.configure(bg=c["card"], fg=c["ink"] if role == "ink" else c["muted"])

        self._url_label.configure(bg=c["subtle"], fg=c["ink"])
        self.qr_canvas.configure(highlightbackground=c["border"])

        for ent in self._entries:
            ent.configure(
                bg=c["input_bg"],
                fg=c["ink"],
                insertbackground=c["ink"],
                readonlybackground=c["subtle"],
                highlightbackground=c["border"],
            )

        self.text_listbox.configure(
            bg=c["input_bg"],
            fg=c["ink"],
            selectbackground=c["accent"],
            selectforeground="#FFFFFF",
        )

        style.configure(
            "Primary.TButton",
            background=c["accent"],
            foreground="#FFFFFF",
            borderwidth=0,
            font=(self._font_family, 9, "bold"),
            padding=(12, 6),
        )
        style.map("Primary.TButton", background=[("active", c["accent_hover"])])

        style.configure(
            "Secondary.TButton",
            background=c["subtle"],
            foreground=c["ink"],
            borderwidth=1,
            bordercolor=c["border"],
            font=(self._font_family, 9),
            padding=(10, 5),
        )
        style.map("Secondary.TButton", background=[("active", c["hover"])])

        style.configure(
            "Card.TCheckbutton",
            background=c["card"],
            foreground=c["ink"],
            font=(self._font_family, 9),
        )
        style.map("Card.TCheckbutton", background=[("active", c["card"])])

        style.configure(
            "Treeview",
            rowheight=30,
            font=(self._font_family, 9),
            background=c["card"],
            fieldbackground=c["card"],
            foreground=c["ink"],
            borderwidth=0,
        )
        style.map("Treeview", background=[("selected", c["accent"])], foreground=[("selected", "#FFFFFF")])
        style.configure(
            "Treeview.Heading",
            background=c["subtle"],
            foreground=c["ink"],
            relief="flat",
            font=(self._font_family, 9, "bold"),
            padding=(6, 6),
        )
        self.file_tree.tag_configure("even", background=c["card"])
        self.file_tree.tag_configure("odd", background=c["row_alt"])

        self.btn_theme.configure(text="☀" if self.theme_name == "dark" else "☾")
        self._sync_search_placeholder_visual()
        self._draw_logo()
        self._update_status_badge()

    def _sync_search_placeholder_visual(self) -> None:
        c = self._c
        if self._search_is_placeholder:
            self.var_search.set(self._tr("search_ph"))
            self.ent_search.configure(fg=c["muted"])
        else:
            self.ent_search.configure(fg=c["ink"])

    def _on_search_focus_in(self, _event: Any = None) -> None:
        if self._search_is_placeholder:
            self._search_is_placeholder = False
            self.var_search.set("")
            self.ent_search.configure(fg=self._c["ink"])

    def _on_search_focus_out(self, _event: Any = None) -> None:
        if not self.var_search.get().strip():
            self._search_is_placeholder = True
            self._sync_search_placeholder_visual()

    def _apply_language(self) -> None:
        self.btn_lang.configure(text=self.lang.upper())
        self.btn_open_web.configure(text=self._tr("open_web"))
        self.lbl_qr_title.configure(text=self._tr("qr_title"))
        self.lbl_qr_sub.configure(text=self._tr("qr_sub"))
        self.btn_copy_url.configure(text=self._tr("copy"))
        if self.lbl_adapter is not None:
            self.lbl_adapter.configure(text=self._tr("adapter"))
        self.lbl_settings.configure(text=self._tr("settings"))
        self.lbl_save_dir.configure(text=self._tr("save_dir"))
        self.btn_choose_dir.configure(text=self._tr("choose"))
        self.btn_open_dir.configure(text=self._tr("open"))
        self.chk_pin.configure(text=self._tr("pin_lock"))
        self.btn_regen_pin.configure(text=self._tr("regen"))
        self.chk_ro.configure(text=self._tr("read_only"))
        self.chk_clip.configure(text=self._tr("auto_clip"))
        self.lbl_files_title.configure(text=self._tr("files_title"))
        self.btn_add_files.configure(text=self._tr("add_files"))
        self.btn_add_folder.configure(text=self._tr("add_folder"))
        self.btn_del_file.configure(text=self._tr("delete"))
        self.file_tree.heading("name", text=self._tr("col_name"))
        self.file_tree.heading("size", text=self._tr("col_size"))
        self.file_tree.heading("sender", text=self._tr("col_sender"))
        self.lbl_text_title.configure(text=self._tr("text_title"))
        self.btn_send_text.configure(text=self._tr("send_text"))
        self.btn_send_clip.configure(text=self._tr("send_clip"))
        self.btn_clear_texts.configure(text=self._tr("clear_texts"))
        self.btn_copy_text.configure(text=self._tr("copy_sel"))
        self.lbl_text_hint.configure(text=self._tr("text_hint"))

        self.file_menu.delete(0, "end")
        self.file_menu.add_command(label=self._tr("ctx_open"), command=self._open_selected_file)
        self.file_menu.add_command(label=self._tr("ctx_reveal"), command=self._reveal_selected_file)
        self.file_menu.add_command(label=self._tr("ctx_copy_name"), command=self._copy_selected_filename)
        self.file_menu.add_separator()
        self.file_menu.add_command(label=self._tr("ctx_delete"), command=self._delete_selected_file)

        self._sync_search_placeholder_visual()
        self._update_status_badge()
        self._refresh_stats()

    def _bind_shortcuts(self) -> None:
        self.root.bind("<Control-o>", lambda _e: self._add_files())
        self.root.bind("<F5>", lambda _e: (self._refresh_files(), self._refresh_texts(), self._refresh_stats()))
        self.file_tree.bind("<Delete>", lambda _e: self._delete_selected_file())

    def _toggle_theme(self) -> None:
        self.theme_name = "dark" if self.theme_name == "light" else "light"
        self._apply_theme()

    def _toggle_language(self) -> None:
        self.lang = "en" if self.lang == "vi" else "vi"
        self._apply_language()

    def _show_toast(self, message: str) -> None:
        self.var_toast.set(message)
        if self._toast_timer is not None:
            try:
                self.root.after_cancel(self._toast_timer)
            except Exception:
                pass
        self._toast_timer = self.root.after(4000, lambda: self.var_toast.set(""))

    def _update_status_badge(self) -> None:
        c = self._c
        if self.controller.is_running:
            self.var_status.set(self._tr("running"))
            self.lbl_status.configure(bg=c["success_bg"], fg=c["success_fg"])
            self.btn_toggle_server.configure(text=self._tr("stop_btn"))
        else:
            self.var_status.set(self._tr("stopped"))
            self.lbl_status.configure(bg=c["danger_bg"], fg=c["danger_fg"])
            self.btn_toggle_server.configure(text=self._tr("start_btn"))

    # --- Server Lifecycle & QR Rendering ------------------------------------

    def _start_or_restart_server(self) -> None:
        pin = self.var_pin_value.get().strip() if self.var_pin_enabled.get() else None
        if self.var_pin_enabled.get() and not pin:
            pin = generate_pin(4)
            self.var_pin_value.set(pin)

        try:
            self.controller.start(
                storage_dir=Path(self.var_dir.get()),
                pin=pin,
                read_only=self.var_read_only.get(),
                auto_clipboard=self.var_auto_clip.get(),
            )
        except Exception as exc:
            self.messagebox.showerror(__app_name__, f"Failed to start LAN server:\n{exc}")
            return

        self._update_status_badge()
        self._update_qr_display()
        self._refresh_files()
        self._refresh_texts()
        self._refresh_stats()

    def _apply_live_settings(self) -> None:
        if not self.controller.is_running:
            return
        raw_pin = self.var_pin_value.get().strip()[:32]
        if raw_pin != self.var_pin_value.get().strip():
            self.var_pin_value.set(raw_pin)

        pin: str | None = raw_pin if self.var_pin_enabled.get() else None
        if self.var_pin_enabled.get() and not pin:
            # If user accidentally cleared PIN while lock is already active, restore current PIN
            existing = self.controller.server.auth.pin if self.controller.server else None
            pin = existing or generate_pin(4)
            self.var_pin_value.set(pin)

        changed = self.controller.update_settings(
            storage_dir=Path(self.var_dir.get()),
            pin=pin,
            update_pin=True,
            read_only=self.var_read_only.get(),
            auto_clipboard=self.var_auto_clip.get(),
        )
        if not changed:
            return
        self._update_qr_display()
        self._refresh_files()
        self._refresh_stats()
        self._show_toast(self._tr("settings_saved"))

    def _toggle_server(self) -> None:
        if self.controller.is_running:
            self.controller.stop()
            self._update_status_badge()
            self._refresh_stats()
        else:
            self._start_or_restart_server()

    def _selected_bare_ip(self) -> str:
        raw = self.var_ip.get().strip()
        return raw.split(" ", 1)[0] if raw else "127.0.0.1"

    def _refresh_network_interfaces(self) -> None:
        prev_ip = self._selected_bare_ip()

        def _worker() -> None:
            if self.controller.server is not None:
                addrs = self.controller.server.refresh_addresses()
            else:
                addrs = list_lan_addresses()

            def _apply() -> None:
                self.addresses = addrs
                labels = [f"{a.ip} ({a.interface})" for a in self.addresses]
                self.ip_combo.configure(values=labels)
                matched = next((lbl for lbl, a in zip(labels, self.addresses) if a.ip == prev_ip), None)
                if matched:
                    self.var_ip.set(matched)
                elif labels:
                    self.var_ip.set(labels[0])
                self._update_qr_display()
                self._show_toast(f"IP: {self._selected_bare_ip()}")

            try:
                self.root.after(0, _apply)
            except Exception:
                pass

        threading.Thread(target=_worker, daemon=True, name="lanbeam-refresh-net").start()

    def _update_qr_display(self) -> None:
        srv = self.controller.server
        if srv is None:
            return
        ip = self._selected_bare_ip()
        display_url = srv.build_share_url(ip=ip, include_pin=False)
        qr_url = srv.build_share_url(ip=ip, include_pin=True)
        self.var_url.set(display_url)

        try:
            qr = generate_qr(qr_url)
        except ValueError:
            qr = generate_qr(display_url)
        canvas = self.qr_canvas
        canvas.delete("all")
        canvas_size = 212
        border = 3
        total_modules = qr.size + border * 2
        cell = max(2, canvas_size // total_modules)
        offset = (canvas_size - cell * total_modules) // 2

        canvas.create_rectangle(0, 0, canvas_size, canvas_size, fill="#FFFFFF", outline="")
        for r, row in enumerate(qr.matrix):
            for c_idx, val in enumerate(row):
                if val:
                    x0 = offset + (c_idx + border) * cell
                    y0 = offset + (r + border) * cell
                    canvas.create_rectangle(x0, y0, x0 + cell, y0 + cell, fill="#111214", outline="")

    # --- Store Event Handling (Thread-Safe & Coalesced) ---------------------

    def _schedule_files_refresh(self, delay_ms: int = 45) -> None:
        if self._files_refresh_job is not None:
            try:
                self.root.after_cancel(self._files_refresh_job)
            except Exception:
                pass
        def _run() -> None:
            self._files_refresh_job = None
            self._refresh_files()
        try:
            self._files_refresh_job = self.root.after(delay_ms, _run)
        except Exception:
            pass

    def _schedule_texts_refresh(self, delay_ms: int = 45) -> None:
        if self._texts_refresh_job is not None:
            try:
                self.root.after_cancel(self._texts_refresh_job)
            except Exception:
                pass
        def _run() -> None:
            self._texts_refresh_job = None
            self._refresh_texts()
        try:
            self._texts_refresh_job = self.root.after(delay_ms, _run)
        except Exception:
            pass

    def _schedule_stats_refresh(self, delay_ms: int = 45) -> None:
        if self._stats_refresh_job is not None:
            try:
                self.root.after_cancel(self._stats_refresh_job)
            except Exception:
                pass
        def _run() -> None:
            self._stats_refresh_job = None
            self._refresh_stats()
        try:
            self._stats_refresh_job = self.root.after(delay_ms, _run)
        except Exception:
            pass

    def _on_store_event(self, event_type: str, data: dict[str, Any]) -> None:
        def _apply() -> None:
            if event_type in {"file_added", "file_deleted", "file_updated", "files_reloaded"}:
                self._schedule_files_refresh()
                self._schedule_stats_refresh()
                if event_type == "file_added" and data.get("name"):
                    self._show_toast(f"{self._tr('new_file_toast')} {data['name']}")
            elif event_type in {"text_added", "text_deleted", "texts_cleared"}:
                self._schedule_texts_refresh()
                if event_type == "text_added":
                    self._show_toast(self._tr("new_text_toast"))
            elif event_type == "peers_updated":
                self._schedule_stats_refresh()

        try:
            self.root.after(0, _apply)
        except Exception:
            pass

    def _refresh_files(self) -> None:
        self.file_tree.delete(*self.file_tree.get_children())
        self._file_id_map.clear()
        if self.controller.store is None:
            return
        query = "" if self._search_is_placeholder else self.var_search.get().strip().lower()
        row_idx = 0
        for item in self.controller.store.list_files():
            if query and query not in item["name"].lower() and query not in item["sender"].lower():
                continue
            fid = item["id"]
            self._file_id_map[fid] = item
            tag = "odd" if row_idx % 2 else "even"
            self.file_tree.insert(
                "",
                "end",
                iid=fid,
                values=(item["name"], format_bytes(item["size"]), item["sender"]),
                tags=(tag,),
            )
            row_idx += 1

    def _refresh_texts(self) -> None:
        self.text_listbox.delete(0, "end")
        self._text_id_list = []
        if self.controller.store is None:
            return
        for item in self.controller.store.list_texts():
            self._text_id_list.append(item)
            preview = item["content"].replace("\n", " ")
            if len(preview) > 95:
                preview = preview[:92] + "..."
            self.text_listbox.insert("end", f"[{item['sender']}] {preview}")

    def _refresh_stats(self) -> None:
        if self.controller.store is None or not self.controller.is_running:
            self.var_stats.set(self._tr("stopped"))
            return
        st = self.controller.store.stats()
        self.var_stats.set(
            self._tr(
                "stats_fmt",
                files=st["file_count"],
                size=format_bytes(st["total_bytes"]),
                peers=st["connected_peers"],
            )
        )

    # --- User Actions -------------------------------------------------------

    def _show_help(self) -> None:
        self.messagebox.showinfo(self._tr("help_title"), self._tr("help_body"))

    def _clear_texts(self) -> None:
        if not self._text_id_list:
            return
        if not self.messagebox.askyesno(__app_name__, self._tr("clear_texts_confirm")):
            return
        self.controller.clear_texts()
        self._refresh_texts()

    def _copy_url(self) -> None:
        url = self.var_url.get()
        if url and url != "—":
            self.root.clipboard_clear()
            self.root.clipboard_append(url)
            self._show_toast(f"{self._tr('copied_url')} {url}")

    def _open_in_browser(self) -> None:
        srv = self.controller.server
        if srv is not None:
            url = f"{srv.scheme}://127.0.0.1:{srv.config.port}"
            if srv.auth.enabled and srv.auth.pin:
                url += f"/?pin={srv.auth.pin}"
            webbrowser.open(url)

    def _choose_dir(self) -> None:
        chosen = self.filedialog.askdirectory(initialdir=self.var_dir.get())
        if chosen:
            self.var_dir.set(chosen)
            self._apply_live_settings()

    def _open_save_dir(self) -> None:
        target = Path(self.var_dir.get())
        target.mkdir(parents=True, exist_ok=True)
        open_path_in_os(target)

    def _regen_pin(self) -> None:
        self.var_pin_value.set(generate_pin(4))
        if self.var_pin_enabled.get():
            self._apply_live_settings()

    def _share_paths_async(self, paths: list[Path]) -> None:
        def _worker() -> None:
            count = self.controller.share_paths(paths)
            try:
                self.root.after(
                    0,
                    lambda: (
                        self._refresh_files(),
                        self._refresh_stats(),
                        self._show_toast(self._tr("files_added", n=count)),
                    ),
                )
            except Exception:
                pass

        threading.Thread(target=_worker, daemon=True).start()

    def _add_files(self) -> None:
        paths = self.filedialog.askopenfilenames()
        if paths:
            self._share_paths_async([Path(p) for p in paths])

    def _add_folder(self) -> None:
        folder = self.filedialog.askdirectory()
        if folder:
            self._share_paths_async([Path(folder)])

    def _show_file_context_menu(self, event: Any) -> None:
        row_id = self.file_tree.identify_row(event.y)
        if row_id:
            if row_id not in self.file_tree.selection():
                self.file_tree.selection_set(row_id)
            self.file_menu.tk_popup(event.x_root, event.y_root)

    def _open_selected_file(self) -> None:
        selected = self.file_tree.selection()
        if not selected or self.controller.store is None:
            return
        rec = self.controller.store.get_file(selected[0])
        if rec and rec.path.exists():
            open_path_in_os(rec.path)

    def _reveal_selected_file(self) -> None:
        selected = self.file_tree.selection()
        if not selected or self.controller.store is None:
            return
        rec = self.controller.store.get_file(selected[0])
        if rec and rec.path.parent.exists():
            open_path_in_os(rec.path.parent)

    def _copy_selected_filename(self) -> None:
        selected = self.file_tree.selection()
        if not selected:
            return
        item = self._file_id_map.get(selected[0])
        if item:
            self.root.clipboard_clear()
            self.root.clipboard_append(item["name"])
            self._show_toast(f"Copied: {item['name']}")

    def _delete_selected_file(self) -> None:
        selected = list(self.file_tree.selection())
        if not selected or self.controller.store is None:
            return
        if len(selected) == 1:
            name = self._file_id_map.get(selected[0], {}).get("name", selected[0])
            prompt = self._tr("delete_confirm_one", name=name)
        else:
            prompt = self._tr("delete_confirm_many", n=len(selected))
        if not self.messagebox.askyesno(__app_name__, prompt):
            return
        for fid in selected:
            self.controller.store.delete_file(fid)
        self._refresh_files()
        self._refresh_stats()

    def _send_text(self) -> None:
        content = self.text_entry.get().strip()
        if not content:
            return
        self.controller.send_text(content)
        self.text_entry.delete(0, "end")
        self._refresh_texts()

    def _send_host_clipboard(self) -> None:
        try:
            content = self.root.clipboard_get().strip()
        except Exception:
            content = ""
        if not content:
            self._show_toast(self._tr("clip_empty"))
            return
        self.controller.send_text(content)
        self._refresh_texts()

    def _copy_selected_text(self) -> None:
        sel = self.text_listbox.curselection()
        if not sel:
            return
        idx = sel[0]
        if 0 <= idx < len(self._text_id_list):
            content = self._text_id_list[idx]["content"]
            self.root.clipboard_clear()
            self.root.clipboard_append(content)
            self._show_toast(self._tr("copied_text"))

    def _on_close(self) -> None:
        peers = self.controller.store.connected_peers_count() if self.controller.store else 0
        if peers > 0:
            msg = (
                f"Đang có {peers} thiết bị kết nối. Bạn có chắc muốn tắt LanBeam không?"
                if self.lang == "vi"
                else f"{peers} device(s) are currently connected. Stop LanBeam and quit?"
            )
            if not self.messagebox.askyesno(__app_name__, msg):
                return
        self.controller.stop()
        self.root.destroy()

    def run(self) -> int:
        self.root.mainloop()
        return 0


def main(argv: list[str] | None = None) -> int:
    raw_args = list(sys.argv[1:] if argv is None else argv)
    initial_paths = [Path(p) for p in raw_args if Path(p).exists()]
    app = LanBeamDesktopApp(initial_paths=initial_paths)
    return app.run()


if __name__ == "__main__":
    raise SystemExit(main())
