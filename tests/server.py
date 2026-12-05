#!/usr/bin/env python3
# bulur testleri icin kucuk HTTP sunucusu (sadece 127.0.0.1; internet gerekmez)
#
# kullanim: python3 -I server.py <rotalar.tsv> <site_klasoru> <port_dosyasi> [istek_logu] [--fallback]
#   - port 0'a baglanir, secilen portu <port_dosyasi>'na yazar (run.sh bunu bekler)
#   - rotalar.tsv: yol<TAB>durum<TAB>content-type<TAB>eylem[<TAB>basliklar]   (# ile baslayan satir yorum)
#       eylem:  file:<site_klasorune gore dosya>   dosyayi gonder (Content-Length ile)
#               nolen:<dosya>                      dosyayi Content-Length OLMADAN gonder (baglanti kapanir)
#               body:<metin>                       metni gonder (\n \t \\ kacislari acilir)
#               redirect:<url>                     Location basligi (durum 301/302/307..)
#       content-type "-" = Content-Type basligi hic gonderilmez
#       basliklar (ops.): "Ad: deger|Ad2: deger" (orn. SourceMap: /maps/x.map). Test bayraklari
#         (basliga yazilmaz): X-Test-No-Head (HEAD -> 405), X-Test-No-Range (Range yok sayilir)
#   - dosya yanitlarinda "Range: bytes=a-b" desteklenir (206 + Content-Range)
#       metinlerde @PORT@ -> sunucunun portu
#   - rotada olmayan yol: site klasorunde dosya varsa uzantisina gore gonderilir; yoksa
#       --fallback ile 200 + text/html (index.html: SPA fallback / soft-404), degilse 404
#   - istek_logu: her istek "<METOD> <yol> range=<Range|-> sent=<govde bayti> t=<epoch>" satiri
import os
import re
import sys
import time
from http.server import BaseHTTPRequestHandler, HTTPServer

if len(sys.argv) < 4:
    sys.stderr.write(__doc__ or "kullanim hatali\n")
    sys.exit(2)
ROUTES_F, SITE, PORT_F = sys.argv[1], os.path.abspath(sys.argv[2]), sys.argv[3]
REQ_LOG = sys.argv[4] if len(sys.argv) > 4 and not sys.argv[4].startswith("--") else None
FALLBACK = "--fallback" in sys.argv[4:]
PORT = 0
EXT = {".js": "application/javascript", ".mjs": "text/javascript", ".cjs": "application/javascript",
       ".html": "text/html; charset=utf-8", ".json": "application/json", ".css": "text/css",
       ".png": "image/png", ".map": "application/json", ".txt": "text/plain",
       ".zip": "application/zip", ".gz": "application/gzip", ".sql": "application/sql", ".csv": "text/csv",
       ".pem": "application/x-pem-file"}


def load_routes():
    r = {}
    with open(ROUTES_F, encoding="utf-8") as f:
        for ln in f:
            ln = ln.rstrip("\n")
            if not ln or ln.startswith("#"):
                continue
            p = ln.split("\t", 4)
            if len(p) >= 4:
                hdrs = {}
                if len(p) == 5:
                    for h in p[4].split("|"):
                        k, _, v = h.partition(":")
                        if k.strip():
                            hdrs[k.strip()] = v.strip()
                r[p[0]] = (int(p[1]), p[2], p[3], hdrs)
    return r


def unesc(s):
    out, i = [], 0
    while i < len(s):
        c = s[i]
        if c == "\\" and i + 1 < len(s):
            n = s[i + 1]
            out.append({"n": "\n", "t": "\t", "\\": "\\"}.get(n, "\\" + n))
            i += 2
            continue
        out.append(c)
        i += 1
    return "".join(out)


def safe_path(rel):
    full = os.path.abspath(os.path.join(SITE, rel.lstrip("/")))
    if full != SITE and not full.startswith(SITE + os.sep):
        return None
    return full


class H(BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.0"

    def log_message(self, fmt, *args):
        pass

    def send(self, code, ctype, body, length=True, extra=None, ranged=False):
        extra = dict(extra or {})
        no_head = extra.pop("X-Test-No-Head", None) is not None
        no_range = extra.pop("X-Test-No-Range", None) is not None
        if self.command == "HEAD" and no_head:
            code, ctype, body, length, extra = 405, "text/plain", b"", True, {}
        rng = self.headers.get("Range", "")
        m = re.match(r"bytes=(\d+)-(\d*)$", rng)
        if ranged and m and not no_range and code == 200 and body:
            a = int(m.group(1)); b = int(m.group(2)) if m.group(2) else len(body) - 1
            b = min(b, len(body) - 1)
            if a <= b:
                extra["Content-Range"] = "bytes %d-%d/%d" % (a, b, len(body))
                code, body = 206, body[a:b + 1]
        if REQ_LOG:
            with open(REQ_LOG, "a", encoding="utf-8") as f:
                f.write("%s %s range=%s sent=%d t=%.3f\n" % (self.command, self.path, rng or "-",
                        0 if self.command == "HEAD" else len(body), time.time()))
        self.send_response(code)
        if ctype != "-":
            self.send_header("Content-Type", ctype)
        for k, v in (extra or {}).items():
            self.send_header(k, v)
        if length:
            self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        if self.command != "HEAD":
            self.wfile.write(body)

    def handle_req(self):
        path = self.path.split("?", 1)[0].split("#", 1)[0]
        routes = load_routes()
        if path in routes:
            code, ctype, act, hdrs = routes[path]
            act = act.replace("@PORT@", str(PORT))
            hdrs = {k: v.replace("@PORT@", str(PORT)) for k, v in hdrs.items()}
            kind, _, arg = act.partition(":")
            if kind == "redirect":
                hdrs["Location"] = arg
                return self.send(code, ctype, b"", extra=hdrs)
            if kind == "body":
                return self.send(code, ctype, unesc(arg).encode("utf-8"), extra=hdrs)
            fp = safe_path(arg)
            if fp is None or not os.path.isfile(fp):
                return self.send(500, "text/plain", b"rota dosyasi yok")
            with open(fp, "rb") as f:
                data = f.read()
            return self.send(code, ctype, data, length=(kind != "nolen"), extra=hdrs, ranged=True)
        fp = safe_path(path)
        if fp and os.path.isfile(fp):
            with open(fp, "rb") as f:
                data = f.read()
            return self.send(200, EXT.get(os.path.splitext(fp)[1], "application/octet-stream"), data, ranged=True)
        if FALLBACK:
            idx = os.path.join(SITE, "index.html")
            data = open(idx, "rb").read() if os.path.isfile(idx) else b"<!DOCTYPE html><html></html>"
            return self.send(200, "text/html; charset=utf-8", data)
        return self.send(404, "text/html", b"<html><body>404</body></html>")

    def do_GET(self):
        self.handle_req()

    def do_HEAD(self):
        self.handle_req()


srv = HTTPServer(("127.0.0.1", 0), H)
PORT = srv.server_address[1]
tmp = PORT_F + ".tmp"
with open(tmp, "w") as f:
    f.write(str(PORT))
os.replace(tmp, PORT_F)
try:
    srv.serve_forever()
except KeyboardInterrupt:
    pass
