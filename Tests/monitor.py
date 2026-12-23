"""Check that sampled counters agree under continuous loopback traffic."""
from concurrent.futures import ThreadPoolExecutor
from contextlib import ExitStack
from pathlib import Path
import http.client, json, os, socket, tempfile, threading, uuid
import forward as f


def verify(folder):
    with ExitStack() as stack:
        server = stack.enter_context(socket.socket())
        server.bind((f.host, 0))
        server.listen(4)
        server.settimeout(5)
        target = server.getsockname()[1]
        ports = set()
        while len(ports) < 4:
            ports.add(f.free_port())
        proxy, api, ss, unused = ports
        proc, start = stack.enter_context(f.launch(folder, "monitor", f.config(proxy, api, ss, unused)))
        f.ready(proc, start, lambda: f.connections(api))
        httpc = http.client.HTTPConnection(f.host, api, timeout=5)
        stack.callback(httpc.close)
        path = "/connections?singbar=1"
        httpc.request("GET", path)
        denied = httpc.getresponse()
        denied.read()
        assert denied.status == 401

        def poll(base=None):
            httpc.request("GET", path + ("&since=" + base if base else ""),
                          headers={"Authorization": "Bearer " + f.token})
            response = httpc.getresponse()
            body = json.loads(response.read())
            assert response.status == 200
            return response.getheader("X-SingBar-Next"), response.getheader("X-SingBar-Base"), body

        cursor, previous, first = poll()
        assert not first["connections"] and previous is None
        if not cursor:
            assert os.getenv("SINGBAR_EXPECT_INCREMENTAL") != "1"
            print("Standard controller returned a full snapshot and enforced authentication")
            return

        source = stack.enter_context(f.connect(proxy, target))
        source.sendall(b"x")
        peer = stack.enter_context(server.accept()[0])
        peer.settimeout(5)
        assert f.read(peer, 1) == b"x"
        rows = {}
        done = threading.Event()

        def transfer():
            block = b"f" * 8192
            while not done.is_set():
                peer.sendall(block)
                assert f.read(source, len(block)) == block
                source.sendall(block)
                assert f.read(peer, len(block)) == block

        with ThreadPoolExecutor(max_workers=1) as worker:
            moving = worker.submit(transfer)
            try:
                for i in range(256):
                    # Force periodic full refreshes while both counters change.
                    base = None if i % 16 == 0 else cursor
                    cursor, previous, body = poll(base)
                    assert uuid.UUID(cursor) and previous == base
                    if not base:
                        rows.clear()
                    else:
                        assert body["removed"] == [] and body["count"] == 1
                        for key, value in body["changes"].items():
                            assert key in rows
                            rows[key] = value
                    for row in body["connections"]:
                        assert row["id"] not in rows
                        rows[row["id"]] = [row["download"], row["upload"]]
                    assert list(rows.values()) == [[body["downloadTotal"], body["uploadTotal"]]]
            finally:
                done.set()
            moving.result(timeout=6)
        assert body["downloadTotal"] > 0 and body["uploadTotal"] > 1
        print("Authenticated monitoring: 256 full/delta samples match both counters under load")


if __name__ == "__main__":
    f.tmp.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory(dir=f.tmp) as name:
        verify(Path(name))
