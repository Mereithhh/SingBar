"""Time offscreen draws or the one-second window sampler with an isolated core."""
from contextlib import ExitStack
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path
import json, os, resource, secrets, shutil, socket, subprocess, sys, tempfile, threading, time

os.umask(0o077)
host = "127.0.0.1"
window = "--idle" in sys.argv[3:]
count = int(os.environ.get("ROWS", "512"))
active = int(os.environ.get("SINGBAR_ACTIVE", "0" if window else "1"))
if not 0 <= active <= count or (not window and not active):
    sys.exit("Live sampling requires 1 <= SINGBAR_ACTIVE <= ROWS")
# Each connection holds two sockets in this process and two in the core.
soft, hard = resource.getrlimit(resource.RLIMIT_NOFILE)
needed = 2 * count + 128
if soft != resource.RLIM_INFINITY and soft < needed:
    if hard != resource.RLIM_INFINITY and hard < needed:
        sys.exit(f"Live benchmark requires at least {needed} file descriptors")
    resource.setrlimit(resource.RLIMIT_NOFILE, (needed, hard))
core = os.environ.get("SINGBOX_BIN") or shutil.which("sing-box")
if not core:
    sys.exit("Set SINGBOX_BIN to the path of the local engine")
core = Path(core).resolve()

def reserve():
    sock = socket.socket()
    sock.bind((host, 0))
    return sock

def stop(process):
    if process.poll() is None:
        process.terminate()
        try:
            process.wait(timeout=3)
        except subprocess.TimeoutExpired:
            process.kill()
            process.wait()

with tempfile.TemporaryDirectory(dir=sys.argv[2]) as scratch, ExitStack() as stack:
    target = stack.enter_context(reserve())
    target.listen(16)
    target.settimeout(5)
    address = f"{host}:{target.getsockname()[1]}"
    with reserve() as a, reserve() as b:
        proxy, control = a.getsockname()[1], b.getsockname()[1]
    token = secrets.token_hex(32)
    config = {
        "log": {"level": "error"},
        "inbounds": [{"type": "mixed", "tag": "mixed-in", "listen": host, "listen_port": proxy}],
        "outbounds": [{"type": "direct", "tag": "DIRECT"}],
        "route": {"rules": [{"ip_cidr": ["127.0.0.0/8"], "outbound": "DIRECT"}]},
        "experimental": {"clash_api": {"external_controller": f"{host}:{control}", "secret": token}},
    }
    Path(scratch, "config.json").write_text(json.dumps(config))
    engine = subprocess.Popen([core, "run", "-c", "config.json"], cwd=scratch, stdout=subprocess.DEVNULL)
    stack.callback(stop, engine)
    deadline = time.monotonic() + 5
    peers = []
    for n in range(count):
        while True:
            try:
                client = stack.enter_context(socket.create_connection((host, proxy), timeout=3))
                break
            except ConnectionRefusedError:
                if n or engine.poll() is not None or time.monotonic() > deadline:
                    raise
                threading.Event().wait(0.025)
        client.sendall(f"CONNECT {address} HTTP/1.1\r\nHost: {address}\r\n\r\n".encode())
        headers = b""
        while b"\r\n\r\n" not in headers:
            block = client.recv(4096)
            assert block and len(headers) < 8192
            headers += block
        assert b"200" in headers.splitlines()[0]
        server = stack.enter_context(target.accept()[0])
        if n < active:
            peers.append((server,client))
    bench = subprocess.Popen([sys.argv[1], scratch, "--live"], stdin=subprocess.PIPE,
                             stdout=subprocess.PIPE, text=True)
    stack.callback(stop, bench)
    extra = (engine.pid, proxy) if window else ()
    print(control, count, token, *extra, sep="\n", file=bench.stdin, flush=True)
    payload = b"x" * 8192
    def transfer():
        for server,client in peers:
            server.sendall(payload)
            assert client.recv(len(payload), socket.MSG_WAITALL) == payload
    if window and peers:
        # Exercise the actual one-second sampler, including the hidden phases.
        # Python's endpoints run separately. Core CPU includes forwarding.
        finished = threading.Event()
        def stream():
            while not finished.wait(0.125):
                transfer()
        pool = stack.enter_context(ThreadPoolExecutor(max_workers=1))
        task = pool.submit(stream)
        stack.callback(task.result)
        stack.callback(finished.set)
    for line in bench.stdout:
        if line.strip() != "sample":
            print(line.strip(), flush=True)
            continue
        transfer()
        print("ready", file=bench.stdin, flush=True)
    assert bench.wait(timeout=5) == 0
