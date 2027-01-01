/* LanBeam Frontend — Zero-dependency offline LAN transfer client */

(() => {
  "use strict";

  const I18N = {
    vi: {
      drop_anywhere: "Thả tệp vào đây để gửi ngay qua Wi-Fi",
      pin_title: "Nhập mã PIN để truy cập",
      pin_subtitle: "Phiên chia sẻ này được bảo vệ bằng mã PIN trên mạng nội bộ.",
      pin_submit: "Mở khóa",
      pin_wrong: "Mã PIN không đúng, vui lòng thử lại.",
      readonly_notice: "Chế độ chỉ đọc: chỉ cho phép xem và tải tệp xuống.",
      dropzone_title: "Kéo thả tệp, nhấn chọn hoặc dán ảnh (Ctrl+V)",
      dropzone_hint: "Hỗ trợ ảnh, video, tài liệu dung lượng lớn — truyền trực tiếp qua Wi-Fi nội bộ",
      choose_files: "Chọn tệp",
      files_heading: "Tệp đã chia sẻ",
      search_files: "Tìm tệp...",
      download_all: "Tải ZIP",
      filter_all: "Tất cả",
      filter_image: "Ảnh",
      filter_video: "Video",
      filter_docs: "Tài liệu",
      filter_other: "Khác",
      no_files_title: "Chưa có tệp nào",
      no_files_sub: "Gửi tệp từ điện thoại hoặc máy tính — mọi thiết bị cùng Wi-Fi sẽ thấy ngay.",
      text_heading: "Văn bản & Liên kết",
      text_placeholder: "Dán link, ghi chú, mã OTP hoặc đoạn code để gửi nhanh giữa máy tính và điện thoại...",
      send_text: "Gửi ngay",
      no_texts_sub: "Chưa có ghi chú nào. Gửi văn bản để sao chép nhanh sang thiết bị khác.",
      qr_heading: "Quét mã từ điện thoại",
      qr_caption: "Mở camera điện thoại cùng mạng Wi-Fi và quét mã để mở ngay, không cần cài app.",
      network_adapter: "Địa chỉ mạng",
      copy: "Sao chép",
      copied: "Đã sao chép!",
      pin_label: "Mã PIN:",
      qr_modal_title: "Kết nối thiết bị mới",
      download: "Tải xuống",
      preview: "Xem trước",
      delete: "Xóa",
      uploading: "Đang tải lên...",
      upload_done: "Đã gửi xong",
      upload_failed: "Gửi thất bại",
      upload_cancelled: "Đã hủy",
      pasted_upload: "Đang gửi ảnh vừa dán...",
      file_received: "Tệp mới:",
      text_received: "Văn bản mới đã đồng bộ",
      just_now: "Vừa xong",
      mins_ago: "{n} phút trước",
      hours_ago: "{n} giờ trước",
      delete_confirm: "Xóa vĩnh viễn tệp này khỏi phiên chia sẻ?",
      delete_text_confirm: "Xóa ghi chú này?",
      clear_texts: "Xóa hết",
      clear_texts_confirm: "Xóa toàn bộ lịch sử văn bản đã chia sẻ?",
      pin_changed_kick: "Mã PIN máy tính vừa thay đổi. Vui lòng nhập mã PIN mới.",
      upload_queued: "Đang chờ lượt...",
    },
    en: {
      drop_anywhere: "Drop files anywhere to beam over Wi-Fi",
      pin_title: "Enter PIN to continue",
      pin_subtitle: "This local Wi-Fi sharing session is protected by a PIN.",
      pin_submit: "Unlock",
      pin_wrong: "Incorrect PIN. Please try again.",
      readonly_notice: "Read-only mode: downloads and previews only.",
      dropzone_title: "Drop files, click to select, or paste (Ctrl+V)",
      dropzone_hint: "Photos, videos, and large files — streamed directly over local Wi-Fi",
      choose_files: "Choose Files",
      files_heading: "Shared Files",
      search_files: "Search files...",
      download_all: "Download ZIP",
      filter_all: "All",
      filter_image: "Images",
      filter_video: "Videos",
      filter_docs: "Docs",
      filter_other: "Other",
      no_files_title: "No shared files yet",
      no_files_sub: "Send files from your phone or computer — every device on this Wi-Fi sees them instantly.",
      text_heading: "Quick Text & Links",
      text_placeholder: "Paste a URL, note, OTP, or code snippet to send instantly across devices...",
      send_text: "Send",
      no_texts_sub: "No snippets yet. Send text to copy it effortlessly on another device.",
      qr_heading: "Scan from Phone",
      qr_caption: "Point your phone camera on the same Wi-Fi to open instantly — no app required.",
      network_adapter: "Network interface",
      copy: "Copy",
      copied: "Copied!",
      pin_label: "PIN:",
      qr_modal_title: "Connect a Device",
      download: "Download",
      preview: "Preview",
      delete: "Delete",
      uploading: "Uploading...",
      upload_done: "Sent",
      upload_failed: "Upload failed",
      upload_cancelled: "Cancelled",
      pasted_upload: "Beaming pasted image...",
      file_received: "New file:",
      text_received: "New text synced",
      just_now: "Just now",
      mins_ago: "{n}m ago",
      hours_ago: "{n}h ago",
      delete_confirm: "Permanently remove this file from the shared session?",
      delete_text_confirm: "Delete this text snippet?",
      clear_texts: "Clear All",
      clear_texts_confirm: "Clear all shared text snippets?",
      pin_changed_kick: "Host PIN changed. Please unlock with the new PIN.",
      upload_queued: "Queued...",
    },
  };

  const MAX_CONCURRENT_UPLOADS = 3;
  const uploadPendingQueue = [];
  let activeUploadsCount = 0;

  const state = {
    lang: localStorage.getItem("lanbeam_lang") || (navigator.language?.toLowerCase().startsWith("vi") ? "vi" : "en"),
    theme: localStorage.getItem("lanbeam_theme") || (window.matchMedia("(prefers-color-scheme: dark)").matches ? "dark" : "light"),
    info: null,
    selectedIp: null,
    files: [],
    texts: [],
    searchQuery: "",
    categoryFilter: "all",
    eventSource: null,
  };

  const $ = (id) => document.getElementById(id);

  function t(key, vars = {}) {
    const dict = I18N[state.lang] || I18N.vi;
    let msg = dict[key] || I18N.en[key] || key;
    for (const [k, v] of Object.entries(vars)) {
      msg = msg.replace(`{${k}}`, String(v));
    }
    return msg;
  }

  function applyI18n() {
    document.documentElement.lang = state.lang;
    $("lang-toggle-btn").textContent = state.lang.toUpperCase();
    document.querySelectorAll("[data-i18n]").forEach((el) => {
      el.textContent = t(el.dataset.i18n);
    });
    document.querySelectorAll("[data-i18n-placeholder]").forEach((el) => {
      el.placeholder = t(el.dataset.i18nPlaceholder);
    });
    renderFiles();
    renderTexts();
  }

  function applyTheme() {
    document.documentElement.setAttribute("data-theme", state.theme);
    $("theme-icon-sun").classList.toggle("hidden", state.theme !== "dark");
    $("theme-icon-moon").classList.toggle("hidden", state.theme === "dark");
    const metaTheme = document.querySelector('meta[name="theme-color"]');
    if (metaTheme) {
      metaTheme.setAttribute("content", state.theme === "dark" ? "#101113" : "#F5F5F2");
    }
  }

  function showToast(message, isError = false) {
    const container = $("toast-container");
    const node = document.createElement("div");
    node.className = `toast${isError ? " error" : ""}`;
    node.textContent = message;
    container.appendChild(node);
    setTimeout(() => {
      node.style.opacity = "0";
      node.style.transition = "opacity 200ms ease";
      setTimeout(() => node.remove(), 220);
    }, 3000);
  }

  function formatBytes(bytes) {
    if (!Number.isFinite(bytes) || bytes < 0) return "0 B";
    const units = ["B", "KB", "MB", "GB", "TB"];
    let val = bytes;
    let idx = 0;
    while (val >= 1024 && idx < units.length - 1) {
      val /= 1024;
      idx += 1;
    }
    return idx === 0 ? `${Math.round(val)} B` : `${val.toFixed(1)} ${units[idx]}`;
  }

  function formatRelativeTime(epochSec) {
    const diff = Math.max(0, Math.floor(Date.now() / 1000 - epochSec));
    if (diff < 60) return t("just_now");
    if (diff < 3600) return t("mins_ago", { n: Math.floor(diff / 60) });
    if (diff < 86400) return t("hours_ago", { n: Math.floor(diff / 3600) });
    return new Date(epochSec * 1000).toLocaleDateString();
  }

  async function copyTextSafe(text) {
    if (!text) return false;
    try {
      if (navigator.clipboard && window.isSecureContext) {
        await navigator.clipboard.writeText(text);
        return true;
      }
    } catch {
      // Fallback below for HTTP LAN origins
    }
    const ta = document.createElement("textarea");
    ta.value = text;
    ta.setAttribute("readonly", "");
    ta.style.position = "fixed";
    ta.style.top = "-9999px";
    document.body.appendChild(ta);
    ta.select();
    let ok = false;
    try {
      ok = document.execCommand("copy");
    } catch {
      ok = false;
    }
    ta.remove();
    return ok;
  }

  function categorySvg(cat) {
    switch (cat) {
      case "image":
        return '<svg viewBox="0 0 24 24" width="19" height="19" fill="none" stroke="currentColor" stroke-width="1.9"><rect x="3" y="3" width="18" height="18" rx="2"/><circle cx="8.5" cy="8.5" r="1.5"/><polyline points="21 15 16 10 5 21"/></svg>';
      case "video":
        return '<svg viewBox="0 0 24 24" width="19" height="19" fill="none" stroke="currentColor" stroke-width="1.9"><polygon points="23 7 16 12 23 17 23 7"/><rect x="1" y="5" width="15" height="14" rx="2"/></svg>';
      case "audio":
        return '<svg viewBox="0 0 24 24" width="19" height="19" fill="none" stroke="currentColor" stroke-width="1.9"><path d="M9 18V5l12-2v13"/><circle cx="6" cy="18" r="3"/><circle cx="18" cy="16" r="3"/></svg>';
      case "pdf":
        return '<svg viewBox="0 0 24 24" width="19" height="19" fill="none" stroke="currentColor" stroke-width="1.9"><path d="M14 2H6a2 2 0 0 0-2 2v16a2 2 0 0 0 2 2h12a2 2 0 0 0 2-2V8z"/><polyline points="14 2 14 8 20 8"/><line x1="8" y1="13" x2="16" y2="13"/><line x1="8" y1="17" x2="13" y2="17"/></svg>';
      case "archive":
        return '<svg viewBox="0 0 24 24" width="19" height="19" fill="none" stroke="currentColor" stroke-width="1.9"><path d="M21 8v13H3V8"/><path d="M1 3h22v5H1z"/><path d="M10 12h4"/></svg>';
      case "text":
        return '<svg viewBox="0 0 24 24" width="19" height="19" fill="none" stroke="currentColor" stroke-width="1.9"><polyline points="16 18 22 12 16 6"/><polyline points="8 6 2 12 8 18"/></svg>';
      default:
        return '<svg viewBox="0 0 24 24" width="19" height="19" fill="none" stroke="currentColor" stroke-width="1.9"><path d="M14 2H6a2 2 0 0 0-2 2v16a2 2 0 0 0 2 2h12a2 2 0 0 0 2-2V8z"/><polyline points="14 2 14 8 20 8"/></svg>';
    }
  }

  function linkifyInto(container, text) {
    const urlRegex = /(https?:\/\/[^\s<]+)/g;
    let lastIndex = 0;
    let match;
    while ((match = urlRegex.exec(text)) !== null) {
      if (match.index > lastIndex) {
        container.appendChild(document.createTextNode(text.slice(lastIndex, match.index)));
      }
      const a = document.createElement("a");
      a.href = match[0];
      a.target = "_blank";
      a.rel = "noopener noreferrer";
      a.textContent = match[0];
      container.appendChild(a);
      lastIndex = match.index + match[0].length;
    }
    if (lastIndex < text.length) {
      container.appendChild(document.createTextNode(text.slice(lastIndex)));
    }
  }

  // --- API & State Hydration -----------------------------------------------

  async function apiJson(url, options = {}) {
    const res = await fetch(url, {
      credentials: "same-origin",
      ...options,
      headers: {
        ...(options.body && typeof options.body === "string" ? { "Content-Type": "application/json" } : {}),
        ...(options.headers || {}),
      },
    });
    const data = await res.json().catch(() => ({}));
    if (!res.ok) {
      const err = new Error(data.error || `HTTP ${res.status}`);
      err.status = res.status;
      err.code = data.code;
      throw err;
    }
    return data;
  }

  function applyReadOnlyUi(readOnly) {
    if (readOnly) {
      $("readonly-banner").classList.remove("hidden");
      $("upload-section").classList.add("hidden");
      $("text-form").classList.add("hidden");
    } else {
      $("readonly-banner").classList.add("hidden");
      $("upload-section").classList.remove("hidden");
      $("text-form").classList.remove("hidden");
    }
  }

  function updateQrDisplay(ip) {
    if (!state.info) return;
    const chosen = ip || state.info.primary_ip;
    state.selectedIp = chosen;
    const scheme = state.info.scheme || location.protocol.replace(":", "") || "http";
    const displayUrl = `${scheme}://${chosen}:${state.info.port}`;
    $("header-url").textContent = displayUrl;
    $("qr-url-text").textContent = displayUrl;
    $("qr-modal-url").textContent = displayUrl;
    const qrSrc = `/api/qr.svg?ip=${encodeURIComponent(chosen)}`;
    $("qr-img").src = qrSrc;
    $("qr-modal-img").src = qrSrc;
  }

  async function boot() {
    applyTheme();
    applyI18n();

    const info = await apiJson("/api/info");
    state.info = info;
    $("host-subtitle").textContent = info.host_name;

    if (info.pin_required && !info.authenticated) {
      $("app-shell").classList.add("hidden");
      $("pin-gate").classList.remove("hidden");
      $("pin-input").focus();
      return;
    }

    $("pin-gate").classList.add("hidden");
    $("app-shell").classList.remove("hidden");

    applyReadOnlyUi(Boolean(info.read_only));

    // Network interface switcher if multiple LAN IPs exist
    const ipSelect = $("ip-select");
    ipSelect.innerHTML = "";
    if (Array.isArray(info.addresses) && info.addresses.length > 1) {
      $("ip-selector-wrap").classList.remove("hidden");
      info.addresses.forEach((addr) => {
        const opt = document.createElement("option");
        opt.value = addr.ip;
        opt.textContent = `${addr.ip} (${addr.interface})`;
        ipSelect.appendChild(opt);
      });
    } else {
      $("ip-selector-wrap").classList.add("hidden");
    }

    if (info.pin_preview) {
      $("pin-badge-row").classList.remove("hidden");
      $("pin-badge-value").textContent = info.pin_preview;
    } else {
      $("pin-badge-row").classList.add("hidden");
    }

    updateQrDisplay(info.primary_ip);

    const [filesRes, textsRes] = await Promise.all([
      apiJson("/api/files"),
      apiJson("/api/texts"),
    ]);
    state.files = filesRes.files || [];
    state.texts = textsRes.texts || [];
    renderFiles();
    renderTexts();
    connectEvents();
  }

  function connectEvents() {
    if (state.eventSource) {
      state.eventSource.close();
    }
    const es = new EventSource("/api/events");
    state.eventSource = es;

    es.addEventListener("connected", (ev) => {
      $("sse-dot").classList.add("online");
      try {
        const d = JSON.parse(ev.data);
        if (d.peers) $("peers-count").textContent = String(d.peers);
      } catch {}
    });

    es.addEventListener("peers_updated", (ev) => {
      try {
        const d = JSON.parse(ev.data);
        $("peers-count").textContent = String(Math.max(1, d.count || 1));
      } catch {}
    });

    es.addEventListener("auth_changed", () => {
      es.close();
      state.eventSource = null;
      $("sse-dot").classList.remove("online");
      $("app-shell").classList.add("hidden");
      $("pin-gate").classList.remove("hidden");
      $("pin-error").textContent = t("pin_changed_kick");
      $("pin-error").classList.remove("hidden");
      $("pin-input").focus();
      showToast(t("pin_changed_kick"), true);
    });

    es.addEventListener("files_reloaded", async () => {
      try {
        const filesRes = await apiJson("/api/files");
        state.files = filesRes.files || [];
        renderFiles();
      } catch {}
    });

    es.addEventListener("settings_updated", (ev) => {
      try {
        const d = JSON.parse(ev.data);
        if (state.info && typeof d.read_only === "boolean") {
          state.info.read_only = d.read_only;
          applyReadOnlyUi(d.read_only);
          renderFiles();
          renderTexts();
        }
      } catch {}
    });

    let filesRenderScheduled = false;
    const scheduleRenderFiles = () => {
      if (filesRenderScheduled) return;
      filesRenderScheduled = true;
      requestAnimationFrame(() => {
        filesRenderScheduled = false;
        renderFiles();
      });
    };

    es.addEventListener("file_added", (ev) => {
      try {
        const file = JSON.parse(ev.data);
        if (!state.files.some((f) => f.id === file.id)) {
          state.files.unshift(file);
          scheduleRenderFiles();
          showToast(`${t("file_received")} ${file.name}`);
        }
      } catch {}
    });

    es.addEventListener("file_updated", (ev) => {
      try {
        const updated = JSON.parse(ev.data);
        const idx = state.files.findIndex((f) => f.id === updated.id);
        if (idx >= 0) {
          state.files[idx] = updated;
          scheduleRenderFiles();
        }
      } catch {}
    });

    es.addEventListener("file_deleted", (ev) => {
      try {
        const { id } = JSON.parse(ev.data);
        state.files = state.files.filter((f) => f.id !== id);
        scheduleRenderFiles();
      } catch {}
    });

    es.addEventListener("text_added", (ev) => {
      try {
        const item = JSON.parse(ev.data);
        if (!state.texts.some((x) => x.id === item.id)) {
          state.texts.unshift(item);
          renderTexts();
          showToast(t("text_received"));
        }
      } catch {}
    });

    es.addEventListener("text_deleted", (ev) => {
      try {
        const { id } = JSON.parse(ev.data);
        state.texts = state.texts.filter((x) => x.id !== id);
        renderTexts();
      } catch {}
    });

    es.addEventListener("texts_cleared", () => {
      state.texts = [];
      renderTexts();
    });

    es.onerror = () => {
      $("sse-dot").classList.remove("online");
    };
  }

  // --- Renderers -----------------------------------------------------------

  function matchesCategory(file, filter) {
    if (filter === "all") return true;
    if (filter === "image") return file.category === "image";
    if (filter === "video") return file.category === "video" || file.category === "audio";
    if (filter === "docs") return file.category === "pdf" || file.category === "text";
    return !["image", "video", "audio", "pdf", "text"].includes(file.category);
  }

  function renderFiles() {
    const listEl = $("file-list");
    const emptyEl = $("files-empty");
    const summaryEl = $("files-summary");
    const dlAllBtn = $("download-all-btn");
    const filterBar = $("filter-bar");

    const q = state.searchQuery.trim().toLowerCase();
    const filtered = state.files.filter((f) => {
      if (!matchesCategory(f, state.categoryFilter)) return false;
      if (!q) return true;
      return f.name.toLowerCase().includes(q) || (f.sender || "").toLowerCase().includes(q);
    });

    const totalSize = state.files.reduce((acc, f) => acc + (f.size || 0), 0);
    summaryEl.textContent = state.files.length > 0 ? `${state.files.length} · ${formatBytes(totalSize)}` : "0";
    dlAllBtn.classList.toggle("hidden", state.files.length === 0);
    if (filterBar) filterBar.classList.toggle("hidden", state.files.length === 0);

    listEl.innerHTML = "";
    if (filtered.length === 0) {
      emptyEl.classList.remove("hidden");
      return;
    }
    emptyEl.classList.add("hidden");

    const readOnly = Boolean(state.info?.read_only);
    const frag = document.createDocumentFragment();

    for (const file of filtered) {
      const row = document.createElement("div");
      row.className = "file-row";

      let visual;
      if (file.category === "image") {
        const thumb = document.createElement("img");
        thumb.className = "file-thumb";
        thumb.src = `/api/files/${encodeURIComponent(file.id)}/preview`;
        thumb.alt = file.name;
        thumb.loading = "lazy";
        thumb.decoding = "async";
        thumb.addEventListener("click", () => openPreview(file));
        visual = thumb;
      } else {
        const badge = document.createElement("div");
        badge.className = "file-badge";
        badge.dataset.cat = file.category || "file";
        badge.innerHTML = categorySvg(file.category);
        visual = badge;
      }

      const info = document.createElement("div");
      info.className = "file-info";

      const nameEl = document.createElement("p");
      nameEl.className = "file-name";
      nameEl.textContent = file.name;
      nameEl.title = file.name;

      const meta = document.createElement("div");
      meta.className = "file-meta";
      const summaryParts = [formatBytes(file.size)];
      if (file.sender) summaryParts.push(file.sender);
      summaryParts.push(formatRelativeTime(file.created_at));
      const summary = document.createElement("span");
      summary.className = "file-meta-summary";
      summary.textContent = summaryParts.join(" · ");
      meta.appendChild(summary);
      if (file.sha256_short) {
        const hash = document.createElement("span");
        hash.className = "file-hash";
        hash.textContent = file.sha256_short;
        hash.title = `SHA-256: ${file.sha256}`;
        meta.appendChild(hash);
      }

      info.append(nameEl, meta);

      const actions = document.createElement("div");
      actions.className = "file-actions";

      if (file.previewable) {
        const previewBtn = document.createElement("button");
        previewBtn.type = "button";
        previewBtn.className = "action-icon-btn";
        previewBtn.title = t("preview");
        previewBtn.setAttribute("aria-label", t("preview"));
        previewBtn.innerHTML = '<svg viewBox="0 0 24 24" width="16" height="16" fill="none" stroke="currentColor" stroke-width="2"><path d="M1 12s4-8 11-8 11 8 11 8-4 8-11 8-11-8-11-8z"/><circle cx="12" cy="12" r="3"/></svg>';
        previewBtn.addEventListener("click", () => openPreview(file));
        actions.appendChild(previewBtn);
      }

      const dlLink = document.createElement("a");
      dlLink.className = "action-icon-btn";
      dlLink.href = `/api/files/${encodeURIComponent(file.id)}/download`;
      dlLink.download = file.name;
      dlLink.title = t("download");
      dlLink.setAttribute("aria-label", t("download"));
      dlLink.innerHTML = '<svg viewBox="0 0 24 24" width="16" height="16" fill="none" stroke="currentColor" stroke-width="2"><path d="M21 15v4a2 2 0 0 1-2 2H5a2 2 0 0 1-2-2v-4"/><polyline points="7 10 12 15 17 10"/><line x1="12" y1="15" x2="12" y2="3"/></svg>';
      actions.appendChild(dlLink);

      if (!readOnly) {
        const delBtn = document.createElement("button");
        delBtn.type = "button";
        delBtn.className = "action-icon-btn danger";
        delBtn.title = t("delete");
        delBtn.setAttribute("aria-label", t("delete"));
        delBtn.innerHTML = '<svg viewBox="0 0 24 24" width="16" height="16" fill="none" stroke="currentColor" stroke-width="2"><polyline points="3 6 5 6 21 6"/><path d="M19 6l-1 14a2 2 0 0 1-2 2H8a2 2 0 0 1-2-2L5 6"/><path d="M10 11v6M14 11v6"/></svg>';
        delBtn.addEventListener("click", () => deleteFile(file.id));
        actions.appendChild(delBtn);
      }

      row.append(visual, info, actions);
      frag.appendChild(row);
    }

    listEl.appendChild(frag);
  }

  function renderTexts() {
    const listEl = $("text-list");
    const emptyEl = $("texts-empty");
    const clearBtn = $("clear-texts-btn");
    const readOnly = Boolean(state.info?.read_only);
    $("texts-count").textContent = String(state.texts.length);
    if (clearBtn) {
      clearBtn.classList.toggle("hidden", readOnly || state.texts.length === 0);
    }

    listEl.innerHTML = "";
    if (state.texts.length === 0) {
      emptyEl.classList.remove("hidden");
      return;
    }
    emptyEl.classList.add("hidden");

    const frag = document.createDocumentFragment();

    for (const item of state.texts) {
      const card = document.createElement("article");
      card.className = "text-item";

      const p = document.createElement("p");
      p.className = "text-content";
      linkifyInto(p, item.content);

      const footer = document.createElement("div");
      footer.className = "text-footer";

      const meta = document.createElement("span");
      meta.textContent = `${item.sender} · ${formatRelativeTime(item.created_at)}`;

      const actions = document.createElement("div");
      actions.className = "text-actions";

      const copyBtn = document.createElement("button");
      copyBtn.type = "button";
      copyBtn.className = "btn btn-secondary btn-sm";
      copyBtn.textContent = t("copy");
      copyBtn.addEventListener("click", async () => {
        const ok = await copyTextSafe(item.content);
        if (ok) {
          copyBtn.textContent = t("copied");
          setTimeout(() => { copyBtn.textContent = t("copy"); }, 1400);
        }
      });
      actions.appendChild(copyBtn);

      if (!readOnly) {
        const delBtn = document.createElement("button");
        delBtn.type = "button";
        delBtn.className = "action-icon-btn danger";
        delBtn.title = t("delete");
        delBtn.innerHTML = '<svg viewBox="0 0 24 24" width="15" height="15" fill="none" stroke="currentColor" stroke-width="2"><line x1="18" y1="6" x2="6" y2="18"/><line x1="6" y1="6" x2="18" y2="18"/></svg>';
        delBtn.addEventListener("click", () => deleteText(item.id));
        actions.appendChild(delBtn);
      }

      footer.append(meta, actions);
      card.append(p, footer);
      frag.appendChild(card);
    }

    listEl.appendChild(frag);
  }

  function escapeHtml(str) {
    return str.replace(/[&<>"']/g, (ch) => ({
      "&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;", "'": "&#39;",
    })[ch]);
  }

  // --- Uploads (Streaming Raw Body with Bounded Concurrency, Speed & Cancel) ---

  function drainUploadQueue() {
    while (activeUploadsCount < MAX_CONCURRENT_UPLOADS && uploadPendingQueue.length > 0) {
      const task = uploadPendingQueue.shift();
      if (!task || task.cancelled) continue;
      activeUploadsCount += 1;
      task.start();
    }
  }

  function uploadFiles(fileList) {
    if (!fileList || fileList.length === 0 || state.info?.read_only) return;
    const queueEl = $("upload-queue");
    queueEl.classList.remove("hidden");

    Array.from(fileList).forEach((file) => {
      const itemEl = document.createElement("div");
      itemEl.className = "upload-item";
      itemEl.innerHTML = `
        <div class="upload-item-top">
          <span class="upload-name">${escapeHtml(file.name)}</span>
          <div class="upload-right">
            <span class="upload-meta">${t("upload_queued")}</span>
            <button type="button" class="upload-cancel" aria-label="Cancel" title="Cancel">✕</button>
          </div>
        </div>
        <div class="progress-track"><div class="progress-fill"></div></div>
      `;
      queueEl.prepend(itemEl);

      const metaEl = itemEl.querySelector(".upload-meta");
      const fillEl = itemEl.querySelector(".progress-fill");
      const cancelBtn = itemEl.querySelector(".upload-cancel");

      let xhr = null;
      const task = {
        cancelled: false,
        start() {
          if (task.cancelled) {
            activeUploadsCount = Math.max(0, activeUploadsCount - 1);
            drainUploadQueue();
            return;
          }
          const startedAt = performance.now();
          metaEl.textContent = t("uploading");

          xhr = new XMLHttpRequest();
          xhr.open("POST", "/api/upload");
          xhr.withCredentials = true;
          xhr.setRequestHeader("Content-Type", file.type || "application/octet-stream");
          xhr.setRequestHeader("X-Filename", encodeURIComponent(file.name));

          const finishSlot = () => {
            activeUploadsCount = Math.max(0, activeUploadsCount - 1);
            drainUploadQueue();
          };

          xhr.upload.onprogress = (ev) => {
            if (!ev.lengthComputable) return;
            const pct = Math.min(100, Math.round((ev.loaded / ev.total) * 100));
            fillEl.style.width = `${pct}%`;
            const elapsedSec = Math.max(0.1, (performance.now() - startedAt) / 1000);
            const bytesPerSec = ev.loaded / elapsedSec;
            const remainingSec = bytesPerSec > 0 ? Math.ceil((ev.total - ev.loaded) / bytesPerSec) : 0;
            const eta = remainingSec > 1 ? ` · ~${remainingSec}s` : "";
            metaEl.textContent = `${pct}% · ${formatBytes(bytesPerSec)}/s${eta}`;
          };

          xhr.onload = () => {
            cancelBtn.remove();
            finishSlot();
            if (xhr.status >= 200 && xhr.status < 300) {
              itemEl.classList.add("done");
              fillEl.style.width = "100%";
              metaEl.textContent = t("upload_done");
              try {
                const res = JSON.parse(xhr.responseText);
                if (res.file && !state.files.some((f) => f.id === res.file.id)) {
                  state.files.unshift(res.file);
                  renderFiles();
                }
              } catch {}
              setTimeout(() => {
                itemEl.remove();
                if (!queueEl.children.length) queueEl.classList.add("hidden");
              }, 2200);
            } else {
              itemEl.classList.add("error");
              let msg = t("upload_failed");
              try {
                msg = JSON.parse(xhr.responseText).error || msg;
              } catch {}
              metaEl.textContent = msg;
              showToast(msg, true);
            }
          };

          xhr.onabort = () => {
            cancelBtn.remove();
            finishSlot();
            itemEl.classList.add("error");
            metaEl.textContent = t("upload_cancelled");
            setTimeout(() => {
              itemEl.remove();
              if (!queueEl.children.length) queueEl.classList.add("hidden");
            }, 1200);
          };

          xhr.onerror = () => {
            cancelBtn.remove();
            finishSlot();
            itemEl.classList.add("error");
            metaEl.textContent = t("upload_failed");
            showToast(t("upload_failed"), true);
          };

          xhr.send(file);
        },
      };

      cancelBtn.addEventListener("click", () => {
        task.cancelled = true;
        if (xhr) {
          xhr.abort();
        } else {
          cancelBtn.remove();
          itemEl.classList.add("error");
          metaEl.textContent = t("upload_cancelled");
          setTimeout(() => {
            itemEl.remove();
            if (!queueEl.children.length) queueEl.classList.add("hidden");
          }, 900);
        }
      });

      uploadPendingQueue.push(task);
    });

    drainUploadQueue();
  }

  // --- Actions -------------------------------------------------------------

  function confirmAction(message, title) {
    return new Promise((resolve) => {
      const modal = $("confirm-modal");
      const titleEl = $("confirm-title");
      const msgEl = $("confirm-message");
      const okBtn = $("confirm-ok-btn");
      const cancelBtn = $("confirm-cancel-btn");
      const backdrop = $("confirm-backdrop");

      titleEl.textContent = title || (state.lang === "vi" ? "Xác nhận xóa" : "Confirm Deletion");
      msgEl.textContent = message;
      okBtn.textContent = t("delete");
      cancelBtn.textContent = state.lang === "vi" ? "Hủy" : "Cancel";

      const cleanup = (result) => {
        modal.classList.add("hidden");
        okBtn.removeEventListener("click", onOk);
        cancelBtn.removeEventListener("click", onCancel);
        backdrop.removeEventListener("click", onCancel);
        document.removeEventListener("keydown", onKey);
        resolve(result);
      };
      const onOk = () => cleanup(true);
      const onCancel = () => cleanup(false);
      const onKey = (ev) => {
        if (ev.key === "Escape") onCancel();
      };

      okBtn.addEventListener("click", onOk);
      cancelBtn.addEventListener("click", onCancel);
      backdrop.addEventListener("click", onCancel);
      document.addEventListener("keydown", onKey);
      modal.classList.remove("hidden");
      cancelBtn.focus();
    });
  }

  async function deleteFile(fileId) {
    if (!(await confirmAction(t("delete_confirm")))) return;
    try {
      await apiJson(`/api/files/${encodeURIComponent(fileId)}`, { method: "DELETE" });
      state.files = state.files.filter((f) => f.id !== fileId);
      renderFiles();
    } catch (err) {
      showToast(err.message, true);
    }
  }

  async function deleteText(textId) {
    if (!(await confirmAction(t("delete_text_confirm")))) return;
    try {
      await apiJson(`/api/texts/${encodeURIComponent(textId)}`, { method: "DELETE" });
      state.texts = state.texts.filter((x) => x.id !== textId);
      renderTexts();
    } catch (err) {
      showToast(err.message, true);
    }
  }

  async function clearAllTexts() {
    if (state.texts.length === 0) return;
    if (!(await confirmAction(t("clear_texts_confirm")))) return;
    try {
      await apiJson("/api/texts", { method: "DELETE" });
      state.texts = [];
      renderTexts();
    } catch (err) {
      showToast(err.message, true);
    }
  }

  async function openPreview(file) {
    $("preview-title").textContent = file.name;
    $("preview-meta").textContent = `${formatBytes(file.size)} · ${file.mime_type}`;
    $("preview-download-btn").href = `/api/files/${encodeURIComponent(file.id)}/download`;
    $("preview-download-btn").download = file.name;

    const body = $("preview-body");
    body.innerHTML = "";
    const previewUrl = `/api/files/${encodeURIComponent(file.id)}/preview`;

    if (file.category === "image") {
      const img = document.createElement("img");
      img.src = previewUrl;
      img.alt = file.name;
      body.appendChild(img);
    } else if (file.category === "video") {
      const video = document.createElement("video");
      video.src = previewUrl;
      video.controls = true;
      video.playsInline = true;
      body.appendChild(video);
    } else if (file.category === "audio") {
      const audio = document.createElement("audio");
      audio.src = previewUrl;
      audio.controls = true;
      body.appendChild(audio);
    } else if (file.category === "pdf") {
      const iframe = document.createElement("iframe");
      iframe.src = previewUrl;
      iframe.title = file.name;
      body.appendChild(iframe);
    } else if (file.category === "text") {
      const pre = document.createElement("pre");
      pre.textContent = "Loading...";
      body.appendChild(pre);
      try {
        const res = await fetch(previewUrl, { credentials: "same-origin" });
        pre.textContent = await res.text();
      } catch {
        pre.textContent = "Unable to load preview.";
      }
    }

    $("preview-modal").classList.remove("hidden");
  }

  function closeModal(modalId) {
    const modal = $(modalId);
    if (!modal) return;
    modal.classList.add("hidden");
    if (modalId === "preview-modal") {
      $("preview-body").innerHTML = "";
    }
  }

  // --- Event Wiring --------------------------------------------------------

  function wireEvents() {
    // Theme toggle
    $("theme-toggle-btn").addEventListener("click", () => {
      state.theme = state.theme === "dark" ? "light" : "dark";
      localStorage.setItem("lanbeam_theme", state.theme);
      applyTheme();
    });

    // Language toggle
    $("lang-toggle-btn").addEventListener("click", () => {
      state.lang = state.lang === "vi" ? "en" : "vi";
      localStorage.setItem("lanbeam_lang", state.lang);
      applyI18n();
    });

    // Clear all texts
    const clearTextsBtn = $("clear-texts-btn");
    if (clearTextsBtn) {
      clearTextsBtn.addEventListener("click", clearAllTexts);
    }

    // Copy URL buttons
    const copyCurrentUrl = async () => {
      const url = $("qr-url-text").textContent;
      if (await copyTextSafe(url)) {
        showToast(`${t("copied")} ${url}`);
      }
    };
    $("copy-url-btn").addEventListener("click", copyCurrentUrl);
    $("qr-copy-btn").addEventListener("click", copyCurrentUrl);

    // QR modal
    $("open-qr-btn").addEventListener("click", () => $("qr-modal").classList.remove("hidden"));

    // IP switcher
    $("ip-select").addEventListener("change", (ev) => {
      updateQrDisplay(ev.target.value);
    });

    // Modal closers
    document.querySelectorAll("[data-close-modal]").forEach((el) => {
      el.addEventListener("click", () => closeModal(el.dataset.closeModal));
    });
    document.addEventListener("keydown", (ev) => {
      if (ev.key === "Escape") {
        closeModal("qr-modal");
        closeModal("preview-modal");
      }
    });

    // PIN form
    $("pin-form").addEventListener("submit", async (ev) => {
      ev.preventDefault();
      $("pin-error").classList.add("hidden");
      try {
        await apiJson("/api/auth", {
          method: "POST",
          body: JSON.stringify({ pin: $("pin-input").value }),
        });
        $("pin-input").value = "";
        await boot();
      } catch (err) {
        $("pin-error").textContent = err.status === 429 ? err.message : t("pin_wrong");
        $("pin-error").classList.remove("hidden");
        $("pin-input").select();
      }
    });

    // File selection & dropzone
    const fileInput = $("file-input");
    const dropzone = $("dropzone");

    $("select-files-btn").addEventListener("click", (ev) => {
      ev.stopPropagation();
      fileInput.click();
    });

    dropzone.addEventListener("click", () => fileInput.click());
    dropzone.addEventListener("keydown", (ev) => {
      if (ev.key === "Enter" || ev.key === " ") {
        ev.preventDefault();
        fileInput.click();
      }
    });

    fileInput.addEventListener("change", () => {
      if (fileInput.files?.length) {
        uploadFiles(fileInput.files);
        fileInput.value = "";
      }
    });

    // Global drag & drop
    let dragCounter = 0;
    window.addEventListener("dragenter", (ev) => {
      if (state.info?.read_only || !ev.dataTransfer?.types?.includes("Files")) return;
      ev.preventDefault();
      dragCounter += 1;
      $("drag-overlay").classList.remove("hidden");
      dropzone.classList.add("is-dragover");
    });

    window.addEventListener("dragover", (ev) => {
      if (state.info?.read_only) return;
      ev.preventDefault();
    });

    window.addEventListener("dragleave", () => {
      dragCounter = Math.max(0, dragCounter - 1);
      if (dragCounter === 0) {
        $("drag-overlay").classList.add("hidden");
        dropzone.classList.remove("is-dragover");
      }
    });

    window.addEventListener("drop", (ev) => {
      if (state.info?.read_only) return;
      ev.preventDefault();
      dragCounter = 0;
      $("drag-overlay").classList.add("hidden");
      dropzone.classList.remove("is-dragover");
      if (ev.dataTransfer?.files?.length) {
        uploadFiles(ev.dataTransfer.files);
      }
    });

    // Search files (debounced for smooth typing with hundreds of shared files)
    let searchTimer = null;
    $("file-search").addEventListener("input", (ev) => {
      state.searchQuery = ev.target.value;
      clearTimeout(searchTimer);
      searchTimer = setTimeout(renderFiles, 80);
    });

    // Category filter chips
    document.querySelectorAll(".filter-chip").forEach((chip) => {
      chip.addEventListener("click", () => {
        state.categoryFilter = chip.dataset.filter || "all";
        document.querySelectorAll(".filter-chip").forEach((c) => c.classList.toggle("active", c === chip));
        renderFiles();
      });
    });

    // Global Ctrl+V paste-to-upload for screenshots & copied files
    window.addEventListener("paste", (ev) => {
      if (state.info?.read_only) return;
      const items = ev.clipboardData?.items;
      if (!items) return;
      const pastedFiles = [];
      for (const item of items) {
        if (item.kind === "file") {
          const blob = item.getAsFile();
          if (blob) {
            const ext = (blob.type && blob.type.split("/")[1]) || "png";
            const name = blob.name && blob.name !== "image.png"
              ? blob.name
              : `screenshot-${new Date().toISOString().replace(/[:.]/g, "-").slice(0, 19)}.${ext}`;
            pastedFiles.push(new File([blob], name, { type: blob.type || "application/octet-stream" }));
          }
        }
      }
      if (pastedFiles.length > 0) {
        ev.preventDefault();
        showToast(t("pasted_upload"));
        uploadFiles(pastedFiles);
      }
    });

    // Text snippet form
    const sendText = async () => {
      const input = $("text-input");
      const content = input.value.trim();
      if (!content) return;
      try {
        const res = await apiJson("/api/texts", {
          method: "POST",
          body: JSON.stringify({ content }),
        });
        input.value = "";
        if (res.text && !state.texts.some((x) => x.id === res.text.id)) {
          state.texts.unshift(res.text);
          renderTexts();
        }
      } catch (err) {
        showToast(err.message, true);
      }
    };

    $("text-form").addEventListener("submit", (ev) => {
      ev.preventDefault();
      sendText();
    });

    $("text-input").addEventListener("keydown", (ev) => {
      if ((ev.ctrlKey || ev.metaKey) && ev.key === "Enter") {
        ev.preventDefault();
        sendText();
      }
    });
  }

  document.addEventListener("DOMContentLoaded", () => {
    wireEvents();
    boot().catch((err) => {
      console.error("LanBeam init error:", err);
      showToast(err.message || "Connection error", true);
    });
  });
})();
