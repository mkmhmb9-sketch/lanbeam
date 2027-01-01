# LanBeam

**AirDrop đa nền tảng qua Wi-Fi nội bộ — Gồm cả Ứng dụng Máy tính (Desktop App), Ứng dụng Điện thoại (Android & iOS), và chế độ CLI/Web cục bộ, hoạt động 100% offline không cần Internet.**

*(Cross-platform offline LAN AirDrop over Wi-Fi — Native Desktop App for Windows/macOS/Linux + Native Flutter Mobile App for Android/iOS + Instant QR Browser mode.)*

---

## Tải về & Cài đặt ngay (Releases)

Vào trang **[GitHub Releases (Bản mới nhất `v1.6.0`)](https://github.com/mkmhmb9-sketch/lanbeam/releases/latest)** để tải sẵn tệp cài đặt, không cần cài Python hay Flutter:

| Thiết bị | Tệp tải về trong Releases | Cách dùng |
|---|---|---|
| **Windows (PC)** | `LanBeam-v1.6.0-Windows.exe` | Nhấp đúp để chạy ngay (có icon LanBeam) |
| **Android (Khuyên dùng)** | `LanBeam-v1.6.0-Android-arm64.apk` | Bản gọn nhẹ (~24 MB), hỗ trợ **Chia sẻ trực tiếp giữa 2 điện thoại** & cài đè cập nhật |
| **Android (Máy cũ 32-bit)** | `LanBeam-v1.6.0-Android-universal.apk` | Bản đa kiến trúc dự phòng |
| **Linux (x64)** | `LanBeam-v1.6.0-Linux` | `chmod +x` rồi chạy trực tiếp |
| **macOS** | Chạy trực tiếp bằng Python 3 | Chạy `python3 lanbeam_app.py` hoặc mở [`LanBeam-macOS.command`](launchers/LanBeam-macOS.command) (không cần cài thư viện ngoài) |
| **iPhone / iPad** | Không cần tải (Quét QR) | Mở camera quét QR trên PC **hoặc điện thoại Android phát LanBeam** |

> [!NOTE]
> **Lưu ý khi cài đặt lần đầu:** Vì LanBeam là phần mềm mã nguồn mở miễn phí (không mua chứng chỉ ký số thương mại):
> - **Windows**: Nếu xuất hiện cảnh báo *Windows protected your PC (SmartScreen)*, bấm **More info** → **Run anyway**. Khi Windows Firewall hỏi quyền mạng, tích chọn **Private networks** để điện thoại kết nối được qua Wi-Fi.
> - **Android**: Cho phép trình duyệt/trình quản lý tệp cài đặt tệp `.apk` (*Cài đặt ứng dụng không xác định*). Các bản cập nhật sau cài đè trực tiếp không cần gỡ bản cũ.

---

## Bộ ứng dụng bao gồm

1. **LanBeam Desktop App** (`lanbeam/gui.py`, `lanbeam_app.py`) — Cửa sổ phần mềm máy tính trực quan (Windows / macOS / Linux, dùng Tkinter có sẵn — **0 thư viện phụ thuộc**):
   - Hỗ trợ **HiDPI** sắc nét, chuyển đổi **Sáng / Tối** và **Tiếng Việt / English**, tìm kiếm tệp tức thì, chọn nhiều tệp, menu chuột phải, phím tắt (`Ctrl+O`, `F5`, `Delete`) và hộp trợ giúp tường lửa (`?`).
   - Hiển thị **mã QR trực tiếp trên cửa sổ**, nút **Gửi Clipboard** 1 chạm, **lưu lịch sử văn bản bền vững**, đổi **mã PIN / Chỉ đọc / thư mục lưu** tức thì mà không làm mất tệp đang chia sẻ.
   - Kèm script nhấp đúp ([LanBeam-Windows.bat](launchers/LanBeam-Windows.bat), [LanBeam-macOS.command](launchers/LanBeam-macOS.command)) và GitHub Actions tự đóng gói thành `.exe` có icon riêng.
2. **LanBeam Mobile App** (`mobile/`) — Ứng dụng điện thoại gốc viết bằng **Flutter (Android & iOS)**:
   - **Chia sẻ trực tiếp giữa 2 điện thoại (Phone-to-Phone P2P Host Mode)**: Bấm **"Phát Wi-Fi từ máy này"** để biến điện thoại thành trạm phát LanBeam kèm mã QR, chạy nền bền bỉ bằng Android Foreground Service + Wi-Fi Lock, hoạt động tốt trên cả Wi-Fi lẫn **Điểm phát sóng di động (Hotspot)** không cần router, và cho phép **iPhone hoặc điện thoại không cài app** quét QR dùng ngay trên trình duyệt.
   - **Tự động dò tìm máy tính & điện thoại tức thì qua UDP Broadcast (<100ms)** ở mọi cổng (kèm quét dự phòng `/api/ping`) và tích hợp **camera quét mã QR** (`mobile_scanner`).
   - **Lưu tệp trực tiếp vào Thư viện & Downloads công khai** (`Pictures/LanBeam`, `Movies/LanBeam`, `Download/LanBeam`) kèm nút **Mở** ngay sau khi tải hoặc khi nhận tệp ở chế độ Host.
   - **Android Share Sheet ("Chia sẻ → LanBeam")**: Chia sẻ ảnh, video, tài liệu hoặc link từ bất kỳ ứng dụng nào sang LanBeam để gửi sang máy tính hoặc phát ngay cho điện thoại khác trong 1 chạm.
   - Xem **ảnh thu nhỏ (thumbnail)** & phóng to ảnh trực tiếp trong app, lọc theo danh mục, hiển thị tốc độ `MB/s`, nút **Dán & Gửi Clipboard** 1 chạm và tự động kết nối lại SSE.
3. **Chế độ quét QR không cần cài app (PWA + CLI)** (`lanbeam.py`):
   - Tối ưu tốc độ truyền với khối 256 KB, nén Gzip + ETag cache, hỗ trợ **dán ảnh chụp màn hình trực tiếp (`Ctrl+V`)**, hủy tải lên giữa chừng, lọc danh mục, chế độ `--https` tùy chọn và xem ảnh thumbnail ngay trên trình duyệt.

---

## 1. Chạy Desktop App trên máy tính

Yêu cầu: **Python 3.9+** (không cần `pip install` thư viện ngoài).

```bash
git clone https://github.com/mkmhmb9-sketch/lanbeam.git
cd lanbeam

# Mở cửa sổ Desktop App (giao diện đồ họa)
python3 lanbeam_app.py
```

Hoặc trên Windows/macOS: nhấp đúp vào `launchers/LanBeam-Windows.bat` (Windows) hoặc `launchers/LanBeam-macOS.command` (macOS).

Nếu muốn cài lệnh toàn hệ thống:

```bash
pip install -e .
lanbeam-gui      # Mở Desktop App
lanbeam          # Chạy chế độ dòng lệnh (CLI)
```

---

## 2. Chạy / Build Mobile App (Android & iOS)

Yêu cầu: **Flutter SDK 3.24+**.

```bash
cd mobile
flutter pub get

# Chạy trực tiếp trên điện thoại Android/iOS đang cắm cáp
flutter run

# Build file cài đặt Android (.apk)
flutter build apk --release
# -> File APK nằm tại: mobile/build/app/outputs/flutter-apk/app-release.apk
```

> **Mẹo**: Trên GitHub, vào tab **Actions → Build Apps (Desktop & Android APK) → Run workflow** để GitHub tự động biên dịch sẵn file `LanBeam.exe` (Windows), bản macOS/Linux và `app-release.apk` (Android) mà không cần cài Flutter hay PyInstaller trên máy!

---

## 3. Chế độ dòng lệnh nhanh (CLI)

```bash
# Chia sẻ ngay một vài tệp hoặc thư mục (không sao chép thừa)
python3 lanbeam.py photo.jpg report.pdf ./slides

# Bảo vệ phiên chia sẻ bằng mã PIN ngẫu nhiên 4 số
python3 lanbeam.py --pin

# Chế độ chỉ đọc (người khác chỉ xem & tải về)
python3 lanbeam.py ./tai-lieu --read-only

# Tự động sao chép văn bản gửi từ điện thoại vào clipboard máy tính
python3 lanbeam.py --clipboard
```

| Tham số CLI | Mô tả |
|---|---|
| `paths...` | Tệp hoặc thư mục muốn chia sẻ sẵn ngay khi khởi động |
| `-p, --port PORT` | Cổng ưu tiên (mặc định `8765`, tự chọn cổng trống nếu bận) |
| `-d, --dir DIR` | Thư mục lưu tệp được tải lên (mặc định `~/Downloads/LanBeam`) |
| `--pin [PIN]` | Bật xác thực mã PIN (để trống để tự sinh 4 chữ số) |
| `--qr-no-pin` | Không nhúng PIN vào URL mã QR |
| `--read-only` | Chỉ cho phép xem trước và tải xuống |
| `--clipboard` | Tự động chép văn bản mới nhận vào clipboard hệ thống |
| `--max-size MB` | Giới hạn dung lượng tối đa mỗi tệp (MB) |
| `--open` | Tự mở giao diện cục bộ trên trình duyệt |
| `--no-qr` | Tắt hiển thị mã QR trên terminal |

---

## Cấu trúc dự án

```text
lanbeam/
├── lanbeam/                 # Core engine + Desktop GUI App (Python stdlib, 0 deps)
│   ├── gui.py               # Cửa sổ Desktop App (Tkinter + Canvas QR + live sync)
│   ├── cli.py               # Giao diện dòng lệnh & mã QR terminal
│   ├── server.py            # HTTP server đa luồng (Streaming, Range, ZIP, SSE)
│   ├── store.py             # Quản lý tệp, ghi chú, SHA-256 & pub/sub thời gian thực
│   ├── qrcode_gen.py        # Bộ tạo mã QR ISO/IEC 18004 thuần Python (SVG & ANSI)
│   ├── security.py          # Chống path traversal, chuẩn hóa tên tệp, HMAC PIN token
│   ├── network.py           # Tự động phát hiện địa chỉ IP LAN & cổng trống
│   ├── clipboard.py         # Đồng bộ clipboard đa nền tảng
│   └── static/              # Giao diện PWA cục bộ offline (HTML, CSS, JS)
├── mobile/                  # Mobile App gốc cho Android & iOS (Flutter)
│   ├── lib/
│   │   ├── main.dart        # Khởi chạy app & theme Sáng/Tối + VI/EN
│   │   ├── models/          # Data models & phân tích URL mã QR
│   │   ├── services/        # HTTP client streaming + SSE thời gian thực
│   │   └── screens/         # Màn hình Kết nối, Quét QR, Quản lý Tệp & Văn bản
│   └── test/                # Unit, HTTP integration & Widget tests
├── launchers/               # Script nhấp đúp mở nhanh trên Windows & macOS
├── tests/                   # Bộ kiểm thử Python (QR, Security, Store, Server, GUI)
├── lanbeam_app.py           # Mở trực tiếp Desktop App
├── lanbeam.py               # Mở trực tiếp CLI
└── .github/workflows/       # CI tự động test & build Desktop/Android APK
```

---

## Kiểm thử (Testing)

```bash
# Kiểm thử Python (Desktop App + Server + QR Code)
python3 -m unittest discover -s tests -v

# Kiểm thử Flutter (Mobile App Android & iOS)
cd mobile && flutter analyze && flutter test
```

## Giấy phép

Phát hành theo giấy phép [MIT](LICENSE).
