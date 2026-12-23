"""Measure full and incremental connection reads on loopback without a GUI."""
from contextlib import ExitStack
from pathlib import Path
from statistics import median
import http.client, json, os, resource, select, socket, tempfile, threading, time

import forward as f


def exercise(folder, engine, count):
    with ExitStack() as stack:
        origin = stack.enter_context(socket.socket())
        origin.bind((f.host, 0))
        origin.listen(16)
        origin.settimeout(5)
        target = origin.getsockname()[1]
        ports = set()
        while len(ports) < 4:
            ports.add(f.free_port())
        port, api, ss, unused = ports
        cfg = (f.clash if engine == 'mihomo' else f.config)(port, api, ss, unused)
        proc, start = stack.enter_context(f.launch(folder, engine, cfg))
        # A controller can respond before routing starts. Wait for a real
        # transfer and for its row to leave the active list before measuring.
        def warm():
            with f.connect(port, target) as client:
                client.sendall(b'P')
                if origin not in select.select([origin, client], [], [], 1)[0]:
                    raise EOFError("proxy closed before origin accepted")
                with origin.accept()[0] as server:
                    server.settimeout(2)
                    assert f.read(server, 1) == b'P'
                    server.sendall(b'R')
                    assert f.read(client, 1) == b'R'

        f.ready(proc, start, warm)
        def settled():
            if f.connections(api):
                raise OSError('warm-up connection still open')
        f.ready(proc, start, settled)
        peers = []
        for i in range(count):
            client = stack.enter_context(f.connect(port, target))
            # Do not treat a SOCKS acknowledgement as proof of an open route.
            client.sendall(b'P')
            try:
                server = stack.enter_context(origin.accept()[0])
            except TimeoutError as exc:
                raise RuntimeError(f'{engine}: no origin socket at {i + 1}/{count}') from exc
            server.settimeout(5)
            assert f.read(server, 1) == b'P'
            peers.append((client, server))
        controller = http.client.HTTPConnection(f.host, api, timeout=5)
        stack.callback(controller.close)
        payload = b'z' * 8192
        cursor = None
        active = {}

        def sample(move):
            nonlocal cursor
            if move:
                client, server = peers[0]
                server.sendall(payload)
                assert f.read(client, len(payload)) == payload
            path = '/connections'
            if engine == 'incremental':
                path += '?singbar=1' + ('&since=' + cursor if cursor else '')
            before = time.perf_counter_ns()
            controller.request('GET', path, headers={'Authorization': 'Bearer ' + f.token})
            response = controller.getresponse()
            body = response.read()
            elapsed = (time.perf_counter_ns() - before) / 1e6
            assert response.status == 200
            snapshot = json.loads(body)
            rows = snapshot['connections'] or []
            if engine == 'incremental':
                if cursor:
                    assert response.getheader('X-SingBar-Base') == cursor
                    assert not rows and not snapshot['removed'] and snapshot['count'] == count
                    for key, values in snapshot['changes'].items():
                        active[key]['download'], active[key]['upload'] = values
                else:
                    active.update((r['id'], r) for r in rows)
                cursor = response.getheader('X-SingBar-Next')
                assert cursor
                rows = list(active.values())
            assert len(rows) == count
            assert all(int(r['metadata']['destinationPort']) == target and
                       r['chains'][0].lower() == 'direct' for r in rows)
            assert sum(r['download'] for r in rows) == snapshot['downloadTotal'] - 1
            return elapsed, len(body), [r['id'] for r in rows], snapshot['downloadTotal']

        _, _, ids, base = sample(False)
        assert len(set(ids)) == count
        seen = set(ids)
        # First check that rate counters advance with a paced download.
        deadline = time.monotonic()
        for i in range(3):
            deadline += 1
            threading.Event().wait(max(0, deadline - time.monotonic()))
            _, _, current, total = sample(bool(peers))
            assert set(current) == seen
            assert total == base + ((i + 1) * len(payload) if peers else 0)
        # Then repeat the same one-active-stream workload without pacing, so
        # CPU time has useful resolution. Never include client JSON in latency.
        times, sizes, reordered = [], [], 0
        cpu = f.cpu(proc)
        for i in range(64):
            elapsed, size, current, total = sample(bool(peers))
            assert set(current) == seen
            assert total == base + ((i + 4) * len(payload) if peers else 0)
            reordered += int(current != ids)
            ids = current
            times.append(elapsed)
            sizes.append(size)
        spent = f.cpu(proc) - cpu
        return dict(median_ms=median(times), p95_ms=sorted(times)[60], body_bytes=median(sizes),
                    cpu_ms_per_cycle=spent * 1000 / len(times), footprint_MiB=f.footprint(proc),
                    reordered=reordered)


def run():
    soft, hard = resource.getrlimit(resource.RLIMIT_NOFILE)
    if soft != resource.RLIM_INFINITY and soft < 1200:
        resource.setrlimit(resource.RLIMIT_NOFILE, (1200, hard))
    f.tmp.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory(dir=f.tmp, prefix='control-') as temp:
        baseline = os.getenv('SINGBAR_BASE_CORE')
        packaged = f.core
        engines = ['full', 'incremental'] if baseline else ['sing-box', 'mihomo']
        if baseline and os.getenv('SINGBAR_COMPARE_MIHOMO') == '1':
            engines.append('mihomo')
        for count in [0, 64, 512]:
            results = {name: [] for name in engines}
            for _ in range(4):
                for engine in engines:
                    f.core = Path(baseline).resolve() if engine == 'full' else packaged
                    result = exercise(Path(temp), engine, count)
                    results[engine].append(result)
                    print('round', count, engine, result, flush=True)
                engines.reverse()
            for engine, rows in results.items():
                print('median', count, engine, {k: round(median(r[k] for r in rows), 3)
                                                for k in rows[0]}, flush=True)


if __name__ == '__main__':
    run()
