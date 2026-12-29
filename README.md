# LanBeam

**AirDrop đa nền tảng qua Wi-Fi nội bộ — Chia sẻ tệp, ảnh, video và văn bản giữa máy tính (Windows / macOS / Linux) và điện thoại (iOS / Android) bằng mã QR, hoàn toàn offline và không cần cài thư viện ngoài.**

*(Cross-platform offline LAN AirDrop over Wi-Fi — share files & text between computers and phones via QR code with zero third-party dependencies.)*

---

## Tính năng nổi bật

- **Không cần Internet, không cần cài app trên điện thoại**: Chạy hoàn toàn trên mạng Wi-Fi nội bộ (LAN). Điện thoại chỉ cần mở camera quét mã QR là gửi/nhận tệp ngay trên trình duyệt.
- **0 thư viện phụ thuộc (Zero dependencies)**: Chỉ dùng thư viện chuẩn của Python 3.9+ — bao gồm cả bộ tạo mã QR chuẩn ISO/IEC 18004 thuần Python (xuất mã QR trực tiếp trên terminal & SVG trên web).
- **Truyền tệp lớn mượt mà (Streaming)**: Stream trực tiếp xuống ổ đĩa theo khối 64 KB (không ngốn RAM), hiển thị tiến độ & tốc độ thực (MB/s), kiểm tra mã băm SHA-256, hỗ trợ HTTP `Range` (tua video/nhạc trực tiếp) và tải gộp tất cả thành `.zip`.
- **Đồng bộ văn bản & liên kết tức thì**: Gửi nhanh link, ghi chú, mã OTP, đoạn code giữa máy tính và điện thoại kèm nút sao chép 1 chạm. Hỗ trợ `--clipboard` để tự động chép vào clipboard máy tính.
- **Cập nhật thời gian thực (SSE)**: Tệp hoặc văn bản mới từ điện thoại xuất hiện ngay lập tức trên máy tính mà không cần tải lại trang.
- **Xem trước trực tiếp**: Xem ảnh, phát video/âm thanh, đọc PDF và tệp code/văn bản ngay trên trình duyệt.
- **Bảo mật nội bộ**: Chống Path Traversal, làm sạch tên tệp đa hệ điều hành, tùy chọn khóa **mã PIN** (`--pin`) và chế độ **chỉ đọc** (`--read-only`).
- **Giao diện song ngữ VI / EN & Sáng / Tối**: Tự động tối ưu cho cả màn hình máy tính lẫn điện thoại.

---

## Bắt đầu nhanh (Quick Start)

Yêu cầu: **Python 3.9 trở lên** (Windows, macOS hoặc Linux).

### Cách 1: Chạy trực tiếp (không cần cài đặt)

```bash
git clone https://github.com/mkmhmb9-sketch/lanbeam.git
cd lanbeam
python3 lanbeam.py
```

### Cách 2: Cài đặt lệnh `lanbeam` toàn hệ thống

```bash
pip install -e .
lanbeam
```

Sau khi chạy, terminal sẽ hiển thị **địa chỉ LAN** và **mã QR**:

1. Đảm bảo điện thoại và máy tính kết nối **cùng một mạng Wi-Fi**.
2. Mở camera điện thoại quét mã QR hiện trên màn hình máy tính.
3. Kéo thả tệp hoặc gửi ghi chú — hai chiều ngay lập tức!

---

## Ví dụ sử dụng CLI

```bash
# Chia sẻ ngay một vài tệp hoặc cả thư mục (không sao chép thừa)
lanbeam photo.jpg report.pdf ./slides

# Bảo vệ phiên chia sẻ bằng mã PIN ngẫu nhiên 4 số
lanbeam --pin

# Đặt mã PIN cố định và yêu cầu nhập thủ công (không nhúng PIN vào mã QR)
lanbeam --pin 2580 --qr-no-pin

# Chế độ chỉ đọc (người khác chỉ xem & tải về, không thể tải lên hoặc xóa)
lanbeam ./tai-lieu --read-only

# Tự động sao chép văn bản gửi từ điện thoại vào clipboard máy tính
lanbeam --clipboard

# Chọn thư mục lưu tệp tải lên, cổng tùy chỉnh và tự mở trình duyệt
lanbeam --dir ~/Desktop/NhanFile --port 9000 --open

# Giới hạn kích thước mỗi tệp tải lên (VD: 500 MB)
lanbeam --max-size 500
```

### Tải tệp lên nhanh từ dòng lệnh (`curl`)

```bash
# Upload trực tiếp dạng stream
curl -X POST --data-binary @demo.pdf -H "X-Filename: demo.pdf" http://192.168.1.10:8765/api/upload

# Hoặc dạng multipart tiêu chuẩn
curl -F "file=@demo.pdf" http://192.168.1.10:8765/api/upload

# Nếu bật --pin:
curl -H "X-LanBeam-Pin: 2580" -F "file=@demo.pdf" http://192.168.1.10:8765/api/upload
```

---

## Danh sách tùy chọn dòng lệnh

| Tham số | Mô tả |
|---|---|
| `paths...` | Tệp hoặc thư mục muốn chia sẻ sẵn ngay khi khởi động |
| `-p, --port PORT` | Cổng ưu tiên (mặc định `8765`, tự chọn cổng trống nếu bận) |
| `-d, --dir DIR` | Thư mục lưu tệp được tải lên (mặc định `~/Downloads/LanBeam`) |
| `--pin [PIN]` | Bật xác thực mã PIN (để trống để tự sinh 4 chữ số) |
| `--qr-no-pin` | Không nhúng PIN vào URL mã QR |
| `--read-only` | Chỉ cho phép xem trước và tải xuống |
| `--clipboard` | Tự động chép văn bản mới nhận vào clipboard hệ thống |
| `--max-size MB` | Giới hạn dung lượng tối đa mỗi tệp (MB) |
| `--name NAME` | Đặt tên hiển thị tùy chỉnh cho máy tính |
| `--open` | Tự mở giao diện web trên trình duyệt khi khởi động |
| `--no-qr` | Tắt hiển thị mã QR trên terminal |

---

## Cấu trúc dự án

```text
lanbeam/
├── lanbeam/
│   ├── cli.py          # Giao diện dòng lệnh & banner QR terminal
│   ├── server.py       # HTTP server đa luồng (Streaming, Range, ZIP, SSE)
│   ├── store.py        # Quản lý tệp, ghi chú, SHA-256 & pub/sub thời gian thực
│   ├── qrcode_gen.py   # Bộ tạo mã QR ISO/IEC 18004 thuần Python (SVG & ANSI)
│   ├── security.py     # Chống path traversal, chuẩn hóa tên tệp, HMAC PIN token
│   ├── network.py      # Tự động phát hiện địa chỉ IP LAN & cổng trống
│   ├── clipboard.py    # Đồng bộ clipboard đa nền tảng (macOS/Linux/Windows)
│   └── static/         # Giao diện web offline (HTML, CSS, JS thuần)
├── tests/              # Bộ kiểm thử đơn vị & tích hợp HTTP
├── lanbeam.py          # File chạy trực tiếp không cần cài đặt
└── pyproject.toml      # Cấu hình đóng gói chuẩn PEP 621
```

---

## Kiểm thử (Testing)

```bash
python3 -m unittest discover -s tests -v
```

## Lưu ý tường lửa (Firewall)

- **Windows**: Lần chạy đầu tiên, chọn **Allow access (Private networks)** trên hộp thoại Windows Defender Firewall để điện thoại cùng Wi-Fi truy cập được.
- **Linux (UFW)**: Nếu tường lửa đang chặn cổng `8765`, cho phép nhanh bằng `sudo ufw allow 8765/tcp`.

---

## Giấy phép

Phát hành theo giấy phép [MIT](LICENSE).
