"""Offer the signed LabNote APK for one hour on a selected LAN interface."""
from datetime import datetime, timedelta
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from ipaddress import ip_address, ip_network
from pathlib import Path
import re
import secrets
import sys
import time

root = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(root / 'work' / 'qr-tools'))
import qrcode

lan = [ip_network(cidr) for cidr in ('10.0.0.0/8', '172.16.0.0/12', '192.168.0.0/16')]
address = ip_address(sys.argv[1])
if not any(address in network for network in lan):
    raise ValueError('Choose a private IPv4 address')
version = re.search(r'^version:\s*([\d.]+)\+', (root / 'pubspec.yaml').read_text(encoding='utf-8'), re.M)[1]
apk = root / 'outputs' / f'LabNote-{version}-Android.apk'
size = apk.stat().st_size
route = '/' + secrets.token_urlsafe(18) + '/' + apk.name


class Download(BaseHTTPRequestHandler):
    def log_message(self, *args):
        pass

    def do_HEAD(self):
        self.download(False)

    def do_GET(self):
        self.download(True)

    def download(self, body):
        if self.path != route:
            self.send_error(404)
            return
        start, end = 0, size - 1
        span = self.headers.get('Range')
        if span:
            match = re.fullmatch(r'bytes=(\d{1,15})-(\d{0,15})', span)
            if match:
                start = int(match[1])
                end = min(end, int(match[2] or end))
            if not match or start > end:
                self.send_response(416)
                self.send_header('Content-Range', f'bytes */{size}')
                self.end_headers()
                return
        self.send_response(206 if span else 200)
        if span:
            self.send_header('Content-Range', f'bytes {start}-{end}/{size}')
        self.send_header('Content-Length', str(end - start + 1))
        self.send_header('Content-Type', 'application/vnd.android.package-archive')
        self.send_header('Content-Disposition', f'attachment; filename="{apk.name}"')
        self.send_header('Accept-Ranges', 'bytes')
        self.send_header('Cache-Control', 'no-store')
        self.end_headers()
        if not body:
            return
        with apk.open('rb') as file:
            file.seek(start)
            remaining = end - start + 1
            while remaining:
                part = file.read(min(remaining, 256 * 1024))
                if not part:
                    break
                self.wfile.write(part)
                remaining -= len(part)


class LocalDownloads(ThreadingHTTPServer):
    def verify_request(self, request, client_address):
        request.settimeout(15)
        return any(ip_address(client_address[0]) in network for network in lan)


with LocalDownloads((str(address), 0), Download) as server:
    url = f'http://{address}:{server.server_port}{route}'
    qr = qrcode.QRCode(error_correction=qrcode.constants.ERROR_CORRECT_M, box_size=9, border=4)
    qr.add_data(url)
    qr.make_image().save(root / 'outputs' / f'LabNote-{version}-Android-QR.png')
    deadline = time.monotonic() + 3600
    print(url, flush=True)
    print('Expires', (datetime.now() + timedelta(hours=1)).astimezone().isoformat(timespec='seconds'), flush=True)
    server.timeout = 1
    while time.monotonic() < deadline:
        server.handle_request()
