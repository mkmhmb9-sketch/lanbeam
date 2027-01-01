"""End-to-end HTTP integration tests for LanBeamServer."""

from __future__ import annotations

import http.client
import io
import json
import tempfile
import threading
import unittest
import urllib.parse
import zipfile
from pathlib import Path

from lanbeam.server import LanBeamServer, ServerConfig
from lanbeam.store import ShareStore


class _RunningServer:
    def __init__(self, **config_kwargs: object) -> None:
        self._tmp = tempfile.TemporaryDirectory()
        self.storage_dir = Path(self._tmp.name)
        self.store = ShareStore(self.storage_dir, max_file_size=config_kwargs.get("max_file_size"))  # type: ignore[arg-type]
        cfg = ServerConfig(host="127.0.0.1", port=0, storage_dir=self.storage_dir, **config_kwargs)  # type: ignore[arg-type]
        self.server = LanBeamServer(cfg, self.store)
        self.port = self.server.config.port
        self._thread = threading.Thread(target=self.server.serve_forever, kwargs={"poll_interval": 0.05}, daemon=True)

    def __enter__(self) -> _RunningServer:
        self._thread.start()
        return self

    def __exit__(self, *args: object) -> None:
        self.server.shutdown()
        self.server.server_close()
        self._thread.join(timeout=2)
        self._tmp.cleanup()

    def request(
        self,
        method: str,
        path: str,
        body: bytes | None = None,
        headers: dict[str, str] | None = None,
    ) -> tuple[int, dict[str, str], bytes]:
        conn = http.client.HTTPConnection("127.0.0.1", self.port, timeout=5)
        try:
            conn.request(method, path, body=body, headers=headers or {})
            resp = conn.getresponse()
            data = resp.read()
            resp_headers = {k.lower(): v for k, v in resp.getheaders()}
            return resp.status, resp_headers, data
        finally:
            conn.close()


class ServerIntegrationTests(unittest.TestCase):
    def test_upload_download_range_zip_and_delete(self) -> None:
        with _RunningServer() as srv:
            # 1. Index & info
            status, headers, body = srv.request("GET", "/")
            self.assertEqual(status, 200)
            self.assertIn(b"LanBeam", body)

            status, _, info_raw = srv.request("GET", "/api/info")
            self.assertEqual(status, 200)
            info = json.loads(info_raw)
            self.assertFalse(info["pin_required"])

            # 2. QR SVG endpoint
            status, headers, svg = srv.request("GET", "/api/qr.svg")
            self.assertEqual(status, 200)
            self.assertIn("image/svg+xml", headers["content-type"])
            self.assertIn(b"<svg", svg)

            # 3. Streaming raw upload with Vietnamese UTF-8 filename
            payload = b"0123456789ABCDEFGHIJKLMNOPQRSTUVWXYZ"
            status, _, up_raw = srv.request(
                "POST",
                "/api/upload",
                body=payload,
                headers={
                    "Content-Type": "text/plain",
                    "X-Filename": urllib.parse.quote("tài liệu mẫu.txt"),
                },
            )
            self.assertEqual(status, 201)
            uploaded = json.loads(up_raw)["file"]
            self.assertEqual(uploaded["name"], "tài liệu mẫu.txt")
            file_id = uploaded["id"]

            # 4. Full download
            status, headers, dl_body = srv.request("GET", f"/api/files/{file_id}/download")
            self.assertEqual(status, 200)
            self.assertEqual(dl_body, payload)
            self.assertIn("attachment", headers["content-disposition"])

            # 5. HTTP Range partial download
            status, headers, partial = srv.request(
                "GET",
                f"/api/files/{file_id}/preview",
                headers={"Range": "bytes=10-19"},
            )
            self.assertEqual(status, 206)
            self.assertEqual(partial, b"ABCDEFGHIJ")
            self.assertEqual(headers["content-range"], f"bytes 10-19/{len(payload)}")

            # 6. Multipart upload (curl -F compatibility)
            boundary = "----LanBeamTestBoundary"
            multipart_body = (
                f"--{boundary}\r\n"
                f'Content-Disposition: form-data; name="file"; filename="second.txt"\r\n'
                f"Content-Type: text/plain\r\n\r\n"
                f"Second file content"
                f"\r\n--{boundary}--\r\n"
            ).encode("utf-8")
            status, _, mp_raw = srv.request(
                "POST",
                "/api/upload",
                body=multipart_body,
                headers={"Content-Type": f"multipart/form-data; boundary={boundary}"},
            )
            self.assertEqual(status, 201)
            self.assertEqual(json.loads(mp_raw)["file"]["name"], "second.txt")

            # 7. Download all as ZIP
            status, headers, zip_bytes = srv.request("GET", "/api/download-all.zip")
            self.assertEqual(status, 200)
            self.assertIn("application/zip", headers["content-type"])
            with zipfile.ZipFile(io.BytesIO(zip_bytes)) as zf:
                names = set(zf.namelist())
                self.assertEqual(names, {"tài liệu mẫu.txt", "second.txt"})
                self.assertEqual(zf.read("second.txt"), b"Second file content")

            # 8. Delete file
            status, _, _ = srv.request("DELETE", f"/api/files/{file_id}")
            self.assertEqual(status, 200)

    def test_text_api(self) -> None:
        with _RunningServer() as srv:
            status, _, created = srv.request(
                "POST",
                "/api/texts",
                body=json.dumps({"content": "Wifi pass: 12345678"}).encode("utf-8"),
                headers={"Content-Type": "application/json"},
            )
            self.assertEqual(status, 201)
            text_id = json.loads(created)["text"]["id"]

            status, _, listed = srv.request("GET", "/api/texts")
            self.assertEqual(status, 200)
            self.assertEqual(len(json.loads(listed)["texts"]), 1)

            status, _, _ = srv.request("DELETE", f"/api/texts/{text_id}")
            self.assertEqual(status, 200)

    def test_pin_protection_flow(self) -> None:
        with _RunningServer(pin="4321") as srv:
            # Unauthenticated API call fails
            status, _, _ = srv.request("GET", "/api/files")
            self.assertEqual(status, 401)

            # Wrong PIN fails
            status, _, _ = srv.request(
                "POST",
                "/api/auth",
                body=json.dumps({"pin": "0000"}).encode("utf-8"),
                headers={"Content-Type": "application/json"},
            )
            self.assertEqual(status, 401)

            # Correct PIN sets HttpOnly cookie
            status, headers, _ = srv.request(
                "POST",
                "/api/auth",
                body=json.dumps({"pin": "4321"}).encode("utf-8"),
                headers={"Content-Type": "application/json"},
            )
            self.assertEqual(status, 200)
            cookie = headers["set-cookie"].split(";")[0]

            # Authenticated request succeeds
            status, _, _ = srv.request("GET", "/api/files", headers={"Cookie": cookie})
            self.assertEqual(status, 200)

            # QR one-tap login via /?pin=4321 redirects and sets cookie
            status, headers, _ = srv.request("GET", "/?pin=4321")
            self.assertEqual(status, 302)
            self.assertEqual(headers["location"], "/")
            self.assertIn("lanbeam_session=", headers["set-cookie"])

    def test_read_only_blocks_mutations(self) -> None:
        with _RunningServer(read_only=True) as srv:
            status, _, _ = srv.request(
                "POST",
                "/api/upload",
                body=b"nope",
                headers={"X-Filename": "nope.txt"},
            )
            self.assertEqual(status, 403)

            status, _, _ = srv.request(
                "POST",
                "/api/texts",
                body=json.dumps({"content": "blocked"}).encode("utf-8"),
                headers={"Content-Type": "application/json"},
            )
            self.assertEqual(status, 403)

    def test_ping_and_cached_static_assets(self) -> None:
        import gzip as gzip_mod

        with _RunningServer(pin="9999") as srv:
            # /api/ping works without auth for Wi-Fi auto-discovery
            status, _, body = srv.request("GET", "/api/ping")
            self.assertEqual(status, 200)
            ping = json.loads(body)
            self.assertTrue(ping["ok"])
            self.assertEqual(ping["app"], "LanBeam")
            self.assertTrue(ping["pin_required"])

            # Static CSS supports gzip + ETag 304
            status, headers, gz_body = srv.request(
                "GET",
                "/static/styles.css",
                headers={"Accept-Encoding": "gzip"},
            )
            self.assertEqual(status, 200)
            self.assertEqual(headers.get("content-encoding"), "gzip")
            self.assertIn("etag", headers)
            decompressed = gzip_mod.decompress(gz_body)
            self.assertIn(b"--bg-canvas", decompressed)

            status304, _, empty_body = srv.request(
                "GET",
                "/static/styles.css",
                headers={"If-None-Match": headers["etag"]},
            )
            self.assertEqual(status304, 304)
            self.assertEqual(empty_body, b"")

    def test_pin_bruteforce_lockout_and_smart_zip(self) -> None:
        with _RunningServer(pin="2468") as srv:
            # 5 wrong PIN attempts trigger HTTP 429 lockout
            for attempt in range(4):
                st, _, _ = srv.request(
                    "POST",
                    "/api/auth",
                    body=json.dumps({"pin": "0000"}).encode("utf-8"),
                    headers={"Content-Type": "application/json"},
                )
                self.assertEqual(st, 401, f"Expected 401 on attempt {attempt + 1}")

            st5, hdrs5, _ = srv.request(
                "POST",
                "/api/auth",
                body=json.dumps({"pin": "0000"}).encode("utf-8"),
                headers={"Content-Type": "application/json"},
            )
            self.assertEqual(st5, 429)
            self.assertIn("retry-after", hdrs5)

            # Even correct PIN is blocked during lockout
            st6, _, _ = srv.request(
                "POST",
                "/api/auth",
                body=json.dumps({"pin": "2468"}).encode("utf-8"),
                headers={"Content-Type": "application/json"},
            )
            self.assertEqual(st6, 429)

            # Changing PIN clears lockout and kicks existing SSE subscribers
            sub = srv.store.subscribe("OldPhone")
            _ = sub.events.get(timeout=1)  # peers_updated from subscribe
            srv.server.update_settings(pin="1122", update_pin=True)
            sentinel = sub.events.get(timeout=1)
            self.assertEqual(sentinel["event"], "__disconnect__")
            srv.store.unsubscribe(sub.client_id)

            # Upload an already-compressed .mp4 and a plain .txt, verify ZIP_STORED vs ZIP_DEFLATED
            auth_hdr = {"X-LanBeam-Pin": "1122"}
            st, _, _ = srv.request(
                "POST",
                "/api/upload",
                body=b"\x00\x00\x00\x18ftypmp42" + b"X" * 2048,
                headers={**auth_hdr, "X-Filename": "clip.mp4"},
            )
            self.assertEqual(st, 201)
            st, _, _ = srv.request(
                "POST",
                "/api/upload",
                body=b"compressible text " * 200,
                headers={**auth_hdr, "X-Filename": "notes.txt"},
            )
            self.assertEqual(st, 201)

            st, hdrs_zip, zip_data = srv.request("GET", "/api/download-all.zip", headers=auth_hdr)
            self.assertEqual(st, 200)
            self.assertEqual(hdrs_zip.get("transfer-encoding"), "chunked")
            with zipfile.ZipFile(io.BytesIO(zip_data)) as zf:
                self.assertIsNone(zf.testzip())
                self.assertEqual(zf.getinfo("clip.mp4").compress_type, zipfile.ZIP_STORED)
                self.assertEqual(zf.getinfo("notes.txt").compress_type, zipfile.ZIP_DEFLATED)

    def test_query_pin_rate_limit_blocks_bruteforce(self) -> None:
        with _RunningServer(pin="7391") as srv:
            for _ in range(4):
                st, hdrs, _ = srv.request("GET", "/?pin=0000")
                self.assertEqual(st, 200)
                self.assertNotIn("set-cookie", hdrs)

            # 5th wrong attempt via /?pin= triggers HTTP 429 lockout
            st5, hdrs5, _ = srv.request("GET", "/?pin=0000")
            self.assertEqual(st5, 429)
            self.assertIn("retry-after", hdrs5)

            # Even correct /?pin= is blocked during lockout
            st6, _, _ = srv.request("GET", "/?pin=7391")
            self.assertEqual(st6, 429)

    def test_preview_xss_headers_for_html_and_svg(self) -> None:
        with _RunningServer() as srv:
            # Upload HTML payload
            st, _, raw = srv.request(
                "POST",
                "/api/upload",
                body=b"<html><script>alert(1)</script></html>",
                headers={"X-Filename": "evil.html", "Content-Type": "text/html"},
            )
            self.assertEqual(st, 201)
            html_id = json.loads(raw)["file"]["id"]

            st, hdrs, _ = srv.request("GET", f"/api/files/{html_id}/preview")
            self.assertEqual(st, 200)
            self.assertTrue(hdrs["content-type"].startswith("text/plain"))
            self.assertEqual(hdrs.get("content-security-policy"), "sandbox")
            self.assertEqual(hdrs.get("x-content-type-options"), "nosniff")

            # Upload SVG payload
            st, _, raw_svg = srv.request(
                "POST",
                "/api/upload",
                body=b'<svg xmlns="http://www.w3.org/2000/svg" onload="alert(1)"></svg>',
                headers={"X-Filename": "icon.svg", "Content-Type": "image/svg+xml"},
            )
            self.assertEqual(st, 201)
            svg_id = json.loads(raw_svg)["file"]["id"]

            st, hdrs_svg, _ = srv.request("GET", f"/api/files/{svg_id}/preview")
            self.assertEqual(st, 200)
            self.assertIn("sandbox", hdrs_svg.get("content-security-policy", ""))

    def test_settings_updated_sse_and_store_resilience(self) -> None:
        import os

        with _RunningServer() as srv:
            sub = srv.store.subscribe("Client")
            _ = sub.events.get(timeout=1)  # peers_updated
            srv.server.update_settings(read_only=True)
            ev = sub.events.get(timeout=1)
            self.assertEqual(ev["event"], "settings_updated")
            self.assertTrue(ev["data"]["read_only"])
            srv.store.unsubscribe(sub.client_id)

        # Verify ShareStore cleans orphaned .lanbeam_tmp_* files and ignores broken symlinks
        with tempfile.TemporaryDirectory() as td:
            d = Path(td)
            orphan = d / ".lanbeam_tmp_deadbeef"
            orphan.write_bytes(b"partial upload")
            good = d / "good.txt"
            good.write_text("ok", encoding="utf-8")
            broken_link = d / "broken_link.txt"
            try:
                os.symlink(str(d / "does_not_exist.txt"), str(broken_link))
            except OSError:
                pass
            store = ShareStore(d)
            self.assertFalse(orphan.exists())
            names = [f["name"] for f in store.list_files()]
            self.assertEqual(names, ["good.txt"])
            store.close()

    def test_preview_etag_304_cache(self) -> None:
        with _RunningServer() as srv:
            st, _, raw = srv.request(
                "POST",
                "/api/upload",
                body=b"\x89PNG\r\n\x1a\n" + b"\x00" * 64,
                headers={"X-Filename": "thumb.png"},
            )
            self.assertEqual(st, 201)
            fid = json.loads(raw)["file"]["id"]

            st1, hdrs1, body1 = srv.request("GET", f"/api/files/{fid}/preview")
            self.assertEqual(st1, 200)
            self.assertIn("etag", hdrs1)
            self.assertIn("max-age=3600", hdrs1.get("cache-control", ""))
            self.assertTrue(body1.startswith(b"\x89PNG"))

            st2, _, body2 = srv.request(
                "GET",
                f"/api/files/{fid}/preview",
                headers={"If-None-Match": hdrs1["etag"]},
            )
            self.assertEqual(st2, 304)
            self.assertEqual(body2, b"")


if __name__ == "__main__":
    unittest.main()
