"""Local SOCKS exit and HTTPS origin. No resolver, adapter, or trust-store changes."""
from pathlib import Path
import socketserver, ssl, subprocess


def fixture(folder):
    root = Path(folder)
    (root / "test.cnf").write_text("""[req]
prompt=no
distinguished_name=dn
x509_extensions=ext
[dn]
CN=check.invalid
[ext]
subjectAltName=DNS:check.invalid
basicConstraints=critical,CA:false
extendedKeyUsage=serverAuth
""")
    subprocess.run(["/usr/bin/openssl", "req", "-x509", "-newkey", "rsa:2048", "-sha256",
                    "-nodes", "-days", "1", "-config", "test.cnf", "-keyout", "key.pem",
                    "-out", "cert.pem"], cwd=root, stderr=subprocess.DEVNULL, check=True)
    context = ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER)
    context.load_cert_chain(root / "cert.pem", root / "key.pem")
    (root / "cert.der").write_bytes(ssl.PEM_cert_to_DER_cert((root / "cert.pem").read_text()))

    class Exit(socketserver.BaseRequestHandler):
        def handle(self):
            sock = self.request
            sock.settimeout(5)
            def read(n):
                data = b""
                while len(data) < n:
                    chunk = sock.recv(n - len(data))
                    assert chunk
                    data += chunk
                return data
            assert read(1) == b"\x05"
            assert 0 in read(read(1)[0])
            sock.sendall(b"\x05\x00")
            assert read(4) == b"\x05\x01\x00\x03"
            host = read(read(1)[0])
            assert read(2) == b"\x01\xbb"
            if host == b"www.gstatic.com":
                # Count actual dial attempts, then refuse the request locally.
                # Nothing is forwarded to the public network.
                with (root / "attempts").open("ab") as counter:
                    counter.write(b"x")
                sock.sendall(b"\x05\x05\x00\x01\x7f\x00\x00\x01\x00\x00")
                return
            assert host == b"check.invalid"
            sock.sendall(b"\x05\x00\x00\x01\x7f\x00\x00\x01\x01\xbb")
            try:
                with context.wrap_socket(sock, server_side=True) as tls:
                    data = b""
                    while b"\r\n\r\n" not in data:
                        block = tls.recv(4096)
                        if not block:
                            return
                        data += block
                        assert len(data) < 16384
                    method, path, _ = data.splitlines()[0].split()
                    assert method == b"HEAD" and b"cookie:" not in data.lower() and b"authorization:" not in data.lower()
                    self.server.paths.append(path)
                    if path == b"/redirect":
                        tls.sendall(b"HTTP/1.1 302 Found\r\nLocation: /unexpected\r\nContent-Length: 0\r\n\r\n")
                    elif path == b"/portal":
                        tls.sendall(b"HTTP/1.1 200 OK\r\nContent-Length: 0\r\n\r\n")
                    elif path == b"/ok":
                        tls.sendall(b"HTTP/1.1 204 No Content\r\n\r\n")
                    else:
                        raise AssertionError("Unexpected URL")
                    tls.recv(1)
            except ssl.SSLError:
                # The first client deliberately has no test trust anchor.
                pass
    server = socketserver.ThreadingTCPServer(("127.0.0.1", 0), Exit)
    server.paths = []
    return server
