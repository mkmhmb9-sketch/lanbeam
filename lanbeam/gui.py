"""Native cross-platform Desktop GUI App for LanBeam (Tkinter, zero external deps)."""

from __future__ import annotations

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
    """Native Tkinter Desktop Window for LanBeam."""

    BG_CANVAS = "#F5F5F2"
    BG_CARD = "#FFFFFF"
    BG_SUBTLE = "#EFEFEA"
    BORDER = "#DCDCD5"
    INK = "#151513"
    INK_MUTED = "#5C5C56"
    ACCENT = "#1B5FE6"
    SUCCESS = "#15803D"
    DANGER = "#DC2626"

    def __init__(self, initial_paths: list[Path] | None = None) -> None:
        import tkinter as tk
        from tkinter import filedialog, messagebox, ttk

        self.tk = tk
        self.ttk = ttk
        self.filedialog = filedialog
        self.messagebox = messagebox

        self.root = tk.Tk()
        self.root.title(f"{__app_name__} Desktop v{__version__} — Wi-Fi AirDrop")
        self.root.geometry("980x660")
        self.root.minsize(820, 560)
        self.root.configure(bg=self.BG_CANVAS)

        self.controller = DesktopController(on_event=self._on_store_event)
        self.addresses: list[NetworkAddress] = list_lan_addresses()
        self._file_id_map: dict[str, dict[str, Any]] = {}
        self._text_id_list: list[dict[str, Any]] = []

        # UI variables
        self.var_ip = tk.StringVar(value=self.addresses[0].ip if self.addresses else "127.0.0.1")
        self.var_dir = tk.StringVar(value=str(self.controller.storage_dir))
        self.var_url = tk.StringVar(value="—")
        self.var_status = tk.StringVar(value="Đang khởi động...")
        self.var_peers = tk.StringVar(value="0 thiết bị đang kết nối")
        self.var_pin_enabled = tk.BooleanVar(value=False)
        self.var_pin_value = tk.StringVar(value=generate_pin(4))
        self.var_read_only = tk.BooleanVar(value=False)
        self.var_auto_clip = tk.BooleanVar(value=True)

        self._configure_styles()
        self._build_layout()
        self.root.protocol("WM_DELETE_WINDOW", self._on_close)

        self._start_or_restart_server()
        if initial_paths:
            self.controller.share_paths(initial_paths)
            self._refresh_files()

    def _configure_styles(self) -> None:
        style = self.ttk.Style(self.root)
        try:
            style.theme_use("clam")
        except Exception:
            pass
        style.configure("Canvas.TFrame", background=self.BG_CANVAS)
        style.configure("Card.TFrame", background=self.BG_CARD)
        style.configure("TLabel", background=self.BG_CARD, foreground=self.INK, font=("Segoe UI", 10))
        style.configure("Muted.TLabel", background=self.BG_CARD, foreground=self.INK_MUTED, font=("Segoe UI", 9))
        style.configure("Title.TLabel", background=self.BG_CANVAS, foreground=self.INK, font=("Segoe UI", 14, "bold"))
        style.configure("CardTitle.TLabel", background=self.BG_CARD, foreground=self.INK, font=("Segoe UI", 11, "bold"))
        style.configure("Primary.TButton", background=self.ACCENT, foreground="#FFFFFF", font=("Segoe UI", 9, "bold"), padding=(12, 6))
        style.map("Primary.TButton", background=[("active", "#154EC2")])
        style.configure("Secondary.TButton", background=self.BG_SUBTLE, foreground=self.INK, font=("Segoe UI", 9), padding=(10, 5))
        style.configure("Card.TCheckbutton", background=self.BG_CARD, foreground=self.INK, font=("Segoe UI", 9))
        style.configure("Treeview", rowheight=28, font=("Segoe UI", 9), background="#FFFFFF", fieldbackground="#FFFFFF")
        style.configure("Treeview.Heading", font=("Segoe UI", 9, "bold"))

    def _make_card(self, parent: Any) -> Any:
        outer = self.tk.Frame(parent, bg=self.BORDER, bd=0, padx=1, pady=1)
        inner = self.tk.Frame(outer, bg=self.BG_CARD, padx=14, pady=12)
        inner.pack(fill="both", expand=True)
        return outer, inner

    def _build_layout(self) -> None:
        tk = self.tk
        ttk = self.ttk

        # Top header bar
        header = tk.Frame(self.root, bg=self.BG_CARD, highlightbackground=self.BORDER, highlightthickness=1)
        header.pack(fill="x", side="top")
        header_inner = tk.Frame(header, bg=self.BG_CARD, padx=18, pady=12)
        header_inner.pack(fill="x")

        title_col = tk.Frame(header_inner, bg=self.BG_CARD)
        title_col.pack(side="left")
        tk.Label(
            title_col,
            text=f"{__app_name__} Desktop",
            bg=self.BG_CARD,
            fg=self.INK,
            font=("Segoe UI", 13, "bold"),
        ).pack(anchor="w")
        tk.Label(
            title_col,
            textvariable=self.var_peers,
            bg=self.BG_CARD,
            fg=self.INK_MUTED,
            font=("Segoe UI", 9),
        ).pack(anchor="w")

        ctrl_col = tk.Frame(header_inner, bg=self.BG_CARD)
        ctrl_col.pack(side="right")

        self.lbl_status = tk.Label(
            ctrl_col,
            textvariable=self.var_status,
            bg="#E9F7EF",
            fg=self.SUCCESS,
            font=("Segoe UI", 9, "bold"),
            padx=10,
            pady=4,
        )
        self.lbl_status.pack(side="left", padx=(0, 10))

        self.btn_toggle_server = ttk.Button(
            ctrl_col,
            text="Dừng phát",
            style="Secondary.TButton",
            command=self._toggle_server,
        )
        self.btn_toggle_server.pack(side="left", padx=(0, 6))

        ttk.Button(
            ctrl_col,
            text="Mở trên trình duyệt",
            style="Primary.TButton",
            command=self._open_in_browser,
        ).pack(side="left")

        # Main two-column body
        body = tk.Frame(self.root, bg=self.BG_CANVAS, padx=16, pady=14)
        body.pack(fill="both", expand=True)
        body.columnconfigure(0, weight=0, minsize=310)
        body.columnconfigure(1, weight=1)
        body.rowconfigure(0, weight=1)

        # LEFT COLUMN: QR Code + Settings
        left = tk.Frame(body, bg=self.BG_CANVAS)
        left.grid(row=0, column=0, sticky="nsew", padx=(0, 14))

        qr_outer, qr_card = self._make_card(left)
        qr_outer.pack(fill="x", pady=(0, 12))

        ttk.Label(qr_card, text="Quét mã QR từ điện thoại", style="CardTitle.TLabel").pack(anchor="w")
        ttk.Label(
            qr_card,
            text="Dùng camera hoặc app LanBeam Mobile (cùng Wi-Fi)",
            style="Muted.TLabel",
        ).pack(anchor="w", pady=(2, 10))

        self.qr_canvas = tk.Canvas(
            qr_card,
            width=210,
            height=210,
            bg="#FFFFFF",
            highlightbackground=self.BORDER,
            highlightthickness=1,
        )
        self.qr_canvas.pack(pady=(0, 10))

        # URL & Copy row
        url_row = tk.Frame(qr_card, bg=self.BG_SUBTLE, padx=8, pady=6)
        url_row.pack(fill="x", pady=(0, 8))
        tk.Label(
            url_row,
            textvariable=self.var_url,
            bg=self.BG_SUBTLE,
            fg=self.INK,
            font=("Consolas", 9, "bold"),
        ).pack(side="left")
        ttk.Button(
            url_row,
            text="Chép",
            style="Secondary.TButton",
            command=self._copy_url,
        ).pack(side="right")

        # Network adapter selector (if multiple LAN IPs)
        if len(self.addresses) > 1:
            ip_row = tk.Frame(qr_card, bg=self.BG_CARD)
            ip_row.pack(fill="x", pady=(2, 0))
            ttk.Label(ip_row, text="Card mạng:", style="Muted.TLabel").pack(side="left", padx=(0, 6))
            ip_combo = ttk.Combobox(
                ip_row,
                textvariable=self.var_ip,
                values=[a.ip for a in self.addresses],
                state="readonly",
                width=18,
            )
            ip_combo.pack(side="right", fill="x", expand=True)
            ip_combo.bind("<<ComboboxSelected>>", lambda _e: self._update_qr_display())

        # Settings card
        cfg_outer, cfg_card = self._make_card(left)
        cfg_outer.pack(fill="both", expand=True)

        ttk.Label(cfg_card, text="Cài đặt phiên chia sẻ", style="CardTitle.TLabel").pack(anchor="w", pady=(0, 8))

        dir_row = tk.Frame(cfg_card, bg=self.BG_CARD)
        dir_row.pack(fill="x", pady=(0, 8))
        ttk.Label(dir_row, text="Thư mục nhận tệp:", style="Muted.TLabel").pack(anchor="w")
        dir_entry_row = tk.Frame(dir_row, bg=self.BG_CARD)
        dir_entry_row.pack(fill="x", pady=(3, 0))
        tk.Entry(
            dir_entry_row,
            textvariable=self.var_dir,
            state="readonly",
            font=("Segoe UI", 8),
            relief="solid",
            bd=1,
        ).pack(side="left", fill="x", expand=True, padx=(0, 4))
        ttk.Button(dir_entry_row, text="Chọn", style="Secondary.TButton", command=self._choose_dir).pack(side="left", padx=(0, 4))
        ttk.Button(dir_entry_row, text="Mở", style="Secondary.TButton", command=self._open_save_dir).pack(side="left")

        pin_row = tk.Frame(cfg_card, bg=self.BG_CARD)
        pin_row.pack(fill="x", pady=(2, 4))
        ttk.Checkbutton(
            pin_row,
            text="Khóa bằng mã PIN:",
            variable=self.var_pin_enabled,
            style="Card.TCheckbutton",
            command=self._start_or_restart_server,
        ).pack(side="left")
        tk.Entry(
            pin_row,
            textvariable=self.var_pin_value,
            width=8,
            font=("Consolas", 10, "bold"),
            justify="center",
        ).pack(side="left", padx=(6, 4))
        ttk.Button(
            pin_row,
            text="Đổi",
            style="Secondary.TButton",
            command=self._regen_pin,
        ).pack(side="left")

        ttk.Checkbutton(
            cfg_card,
            text="Chế độ chỉ đọc (chỉ cho phép tải xuống)",
            variable=self.var_read_only,
            style="Card.TCheckbutton",
            command=self._start_or_restart_server,
        ).pack(anchor="w", pady=2)

        ttk.Checkbutton(
            cfg_card,
            text="Tự chép văn bản mới vào Clipboard",
            variable=self.var_auto_clip,
            style="Card.TCheckbutton",
            command=self._start_or_restart_server,
        ).pack(anchor="w", pady=2)

        # RIGHT COLUMN: Shared Files + Quick Text
        right = tk.Frame(body, bg=self.BG_CANVAS)
        right.grid(row=0, column=1, sticky="nsew")
        right.rowconfigure(0, weight=3)
        right.rowconfigure(1, weight=2)
        right.columnconfigure(0, weight=1)

        # Files card
        files_outer, files_card = self._make_card(right)
        files_outer.grid(row=0, column=0, sticky="nsew", pady=(0, 12))

        files_hdr = tk.Frame(files_card, bg=self.BG_CARD)
        files_hdr.pack(fill="x", pady=(0, 8))
        ttk.Label(files_hdr, text="Tệp đang chia sẻ & đã nhận", style="CardTitle.TLabel").pack(side="left")

        file_btns = tk.Frame(files_hdr, bg=self.BG_CARD)
        file_btns.pack(side="right")
        ttk.Button(file_btns, text="+ Thêm tệp", style="Primary.TButton", command=self._add_files).pack(side="left", padx=(0, 6))
        ttk.Button(file_btns, text="+ Thư mục", style="Secondary.TButton", command=self._add_folder).pack(side="left", padx=(0, 6))
        ttk.Button(file_btns, text="Xóa", style="Secondary.TButton", command=self._delete_selected_file).pack(side="left")

        tree_wrap = tk.Frame(files_card, bg=self.BG_CARD)
        tree_wrap.pack(fill="both", expand=True)

        self.file_tree = ttk.Treeview(
            tree_wrap,
            columns=("name", "size", "sender"),
            show="headings",
            selectmode="browse",
        )
        self.file_tree.heading("name", text="Tên tệp (nhấp đúp để mở)")
        self.file_tree.heading("size", text="Dung lượng")
        self.file_tree.heading("sender", text="Thiết bị gửi")
        self.file_tree.column("name", width=260, anchor="w")
        self.file_tree.column("size", width=90, anchor="e")
        self.file_tree.column("sender", width=160, anchor="w")

        tree_scroll = ttk.Scrollbar(tree_wrap, orient="vertical", command=self.file_tree.yview)
        self.file_tree.configure(yscrollcommand=tree_scroll.set)
        self.file_tree.pack(side="left", fill="both", expand=True)
        tree_scroll.pack(side="right", fill="y")
        self.file_tree.bind("<Double-1>", lambda _e: self._open_selected_file())

        # Quick Text card
        text_outer, text_card = self._make_card(right)
        text_outer.grid(row=1, column=0, sticky="nsew")

        ttk.Label(text_card, text="Văn bản & Liên kết tức thì", style="CardTitle.TLabel").pack(anchor="w", pady=(0, 6))

        composer = tk.Frame(text_card, bg=self.BG_CARD)
        composer.pack(fill="x", pady=(0, 8))
        self.text_entry = tk.Entry(composer, font=("Segoe UI", 10), relief="solid", bd=1)
        self.text_entry.pack(side="left", fill="x", expand=True, ipady=4, padx=(0, 8))
        self.text_entry.bind("<Return>", lambda _e: self._send_text())
        ttk.Button(composer, text="Gửi sang ĐT", style="Primary.TButton", command=self._send_text).pack(side="left")

        text_list_wrap = tk.Frame(text_card, bg=self.BG_CARD)
        text_list_wrap.pack(fill="both", expand=True)
        self.text_listbox = tk.Listbox(
            text_list_wrap,
            font=("Segoe UI", 9),
            activestyle="none",
            relief="solid",
            bd=1,
            highlightthickness=0,
        )
        text_scroll = ttk.Scrollbar(text_list_wrap, orient="vertical", command=self.text_listbox.yview)
        self.text_listbox.configure(yscrollcommand=text_scroll.set)
        self.text_listbox.pack(side="left", fill="both", expand=True)
        text_scroll.pack(side="right", fill="y")

        text_footer = tk.Frame(text_card, bg=self.BG_CARD)
        text_footer.pack(fill="x", pady=(6, 0))
        ttk.Label(text_footer, text="Nhấp đúp vào dòng văn bản để sao chép vào clipboard", style="Muted.TLabel").pack(side="left")
        ttk.Button(text_footer, text="Sao chép dòng chọn", style="Secondary.TButton", command=self._copy_selected_text).pack(side="right")
        self.text_listbox.bind("<Double-1>", lambda _e: self._copy_selected_text())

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
            self.messagebox.showerror(__app_name__, f"Không thể khởi động máy chủ LAN:\n{exc}")
            return

        self.var_status.set("● Đang phát Wi-Fi")
        self.lbl_status.configure(bg="#E9F7EF", fg=self.SUCCESS)
        self.btn_toggle_server.configure(text="Dừng phát")
        self._update_qr_display()
        self._refresh_files()
        self._refresh_texts()
        self._refresh_peers()

    def _toggle_server(self) -> None:
        if self.controller.is_running:
            self.controller.stop()
            self.var_status.set("○ Đã dừng")
            self.lbl_status.configure(bg="#FEECEC", fg=self.DANGER)
            self.btn_toggle_server.configure(text="Bắt đầu phát")
            self.var_peers.set("Máy chủ tạm dừng")
        else:
            self._start_or_restart_server()

    def _update_qr_display(self) -> None:
        srv = self.controller.server
        if srv is None:
            return
        ip = self.var_ip.get()
        display_url = srv.build_share_url(ip=ip, include_pin=False)
        qr_url = srv.build_share_url(ip=ip, include_pin=True)
        self.var_url.set(display_url)

        qr = generate_qr(qr_url)
        canvas = self.qr_canvas
        canvas.delete("all")
        canvas_size = 210
        border = 3
        total_modules = qr.size + border * 2
        cell = max(2, canvas_size // total_modules)
        offset = (canvas_size - cell * total_modules) // 2

        canvas.create_rectangle(0, 0, canvas_size, canvas_size, fill="#FFFFFF", outline="")
        for r, row in enumerate(qr.matrix):
            for c, val in enumerate(row):
                if val:
                    x0 = offset + (c + border) * cell
                    y0 = offset + (r + border) * cell
                    canvas.create_rectangle(x0, y0, x0 + cell, y0 + cell, fill="#111214", outline="")

    # --- Store Event Handling (Thread-Safe) ---------------------------------

    def _on_store_event(self, event_type: str, _data: dict[str, Any]) -> None:
        def _apply() -> None:
            if event_type in {"file_added", "file_deleted"}:
                self._refresh_files()
            elif event_type in {"text_added", "text_deleted"}:
                self._refresh_texts()
            elif event_type == "peers_updated":
                self._refresh_peers()

        try:
            self.root.after(0, _apply)
        except Exception:
            pass

    def _refresh_files(self) -> None:
        self.file_tree.delete(*self.file_tree.get_children())
        self._file_id_map.clear()
        if self.controller.store is None:
            return
        for item in self.controller.store.list_files():
            fid = item["id"]
            self._file_id_map[fid] = item
            self.file_tree.insert(
                "",
                "end",
                iid=fid,
                values=(item["name"], format_bytes(item["size"]), item["sender"]),
            )

    def _refresh_texts(self) -> None:
        self.text_listbox.delete(0, "end")
        self._text_id_list = []
        if self.controller.store is None:
            return
        for item in self.controller.store.list_texts():
            self._text_id_list.append(item)
            preview = item["content"].replace("\n", " ")
            if len(preview) > 90:
                preview = preview[:87] + "..."
            self.text_listbox.insert("end", f"[{item['sender']}] {preview}")

    def _refresh_peers(self) -> None:
        if self.controller.store is None:
            self.var_peers.set("0 thiết bị đang kết nối")
            return
        count = self.controller.store.connected_peers_count()
        self.var_peers.set(f"{count} thiết bị đang kết nối trực tiếp")

    # --- User Actions -------------------------------------------------------

    def _copy_url(self) -> None:
        url = self.var_url.get()
        if url and url != "—":
            self.root.clipboard_clear()
            self.root.clipboard_append(url)
            self.var_peers.set(f"Đã sao chép: {url}")

    def _open_in_browser(self) -> None:
        srv = self.controller.server
        if srv is not None:
            webbrowser.open(f"http://127.0.0.1:{srv.config.port}")

    def _choose_dir(self) -> None:
        chosen = self.filedialog.askdirectory(initialdir=self.var_dir.get(), title="Chọn thư mục lưu tệp LanBeam")
        if chosen:
            self.var_dir.set(chosen)
            self._start_or_restart_server()

    def _open_save_dir(self) -> None:
        target = Path(self.var_dir.get())
        target.mkdir(parents=True, exist_ok=True)
        open_path_in_os(target)

    def _regen_pin(self) -> None:
        self.var_pin_value.set(generate_pin(4))
        if self.var_pin_enabled.get():
            self._start_or_restart_server()

    def _add_files(self) -> None:
        paths = self.filedialog.askopenfilenames(title="Chọn tệp để chia sẻ qua Wi-Fi")
        if paths:
            self.controller.share_paths([Path(p) for p in paths])
            self._refresh_files()

    def _add_folder(self) -> None:
        folder = self.filedialog.askdirectory(title="Chọn thư mục để chia sẻ qua Wi-Fi")
        if folder:
            self.controller.share_paths([Path(folder)])
            self._refresh_files()

    def _open_selected_file(self) -> None:
        selected = self.file_tree.selection()
        if not selected or self.controller.store is None:
            return
        rec = self.controller.store.get_file(selected[0])
        if rec and rec.path.exists():
            open_path_in_os(rec.path)

    def _delete_selected_file(self) -> None:
        selected = self.file_tree.selection()
        if not selected or self.controller.store is None:
            return
        self.controller.store.delete_file(selected[0])
        self._refresh_files()

    def _send_text(self) -> None:
        content = self.text_entry.get().strip()
        if not content:
            return
        self.controller.send_text(content)
        self.text_entry.delete(0, "end")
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
            self.var_peers.set("Đã sao chép văn bản vào clipboard!")

    def _on_close(self) -> None:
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
