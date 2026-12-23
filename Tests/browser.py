"""Opt-in: use installed Chrome headlessly with the production guest launch options."""
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
import os, secrets, signal, socket, subprocess as sp, sys, tempfile, threading
import forward as f


class Origin(BaseHTTPRequestHandler):
    def do_GET(self):
        if self.path != '/probe':
            self.send_error(404)
            return
        self.server.hits += 1
        if self.server.observe:
            self.server.rows = f.connections(self.server.api)
        message = self.server.nonce
        self.send_response(200)
        self.send_header('Content-Type', 'text/html')
        self.send_header('Content-Length', str(len(message)))
        self.end_headers()
        self.wfile.write(message)

    def log_message(self, *args):
        pass


def origin():
    server = ThreadingHTTPServer((f.host, 0), Origin)
    server.observe = False
    server.hits = 0
    server.nonce = secrets.token_hex(24).encode()
    threading.Thread(target=server.serve_forever, daemon=True).start()
    return server


def check():
    if not __debug__:
        raise RuntimeError("Browser checks need Python assertions enabled")
    f.tmp.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory(dir=f.tmp, prefix='browser ') as tmp, origin() as target, origin() as bypass:
        folder = Path(tmp).resolve()
        tool = folder/'guest-test'
        sp.run(['xcrun','swiftc','-swift-version','5','-parse-as-library',
                f.root/'Sources/GuestChrome.swift',f.root/'Tests/GuestTest.swift','-o',tool],check=True)
        port = f.free_port()
        api = f.free_port()
        while api == port:
            api = f.free_port()
        target.observe, target.api = True, api
        cfg = f.config(port,api,0,0)
        cfg['outbounds'] = [{'type':'direct','tag':'guest-route'}]
        cfg['route'] = {'rules':[
            {'domain':['singbar.test'],'port':[bypass.server_port],'action':'route','outbound':'guest-route',
             'override_address': f.host,'override_port':target.server_port},
            {'action':'reject'}]}

        def visit(*flags):
            command = [tool,folder,str(port),str(bypass.server_port),*flags]
            with sp.Popen(command, stdout=sp.PIPE, start_new_session=True) as guest:
                try:
                    output, _ = guest.communicate(timeout=25)
                except sp.TimeoutExpired:
                    os.killpg(guest.pid, signal.SIGTERM)
                    raise
                assert guest.returncode == 0
            assert not list((folder/'com.mereith.SingBar.browser').iterdir())
            return output

        with f.launch(folder,'sing-box',cfg) as (proc,start):
            f.ready(proc,start,lambda:f.connections(api))
            through = visit()
            assert target.nonce in through and target.hits == 1 and bypass.hits == 0
            assert any('domain=singbar.test ' in row['rule'] and 'guest-route' in row['chains']
                       and row['metadata']['destinationIP']==f.host
                       and int(row['metadata']['destinationPort'])==target.server_port
                       for row in target.rows)
        stopped = visit()
        assert target.nonce not in stopped and target.hits == 1 and bypass.hits == 0
        # Headless Chrome may return an empty DOM on navigation errors.
        # Prove the same test hostname would resolve to our bypass listener.
        direct = visit('--control')
        assert bypass.nonce in direct and bypass.hits == 1 and target.hits == 1
        target.shutdown()
        bypass.shutdown()
        print('Chrome: verified proxy route, no direct fallback after stop, direct control OK, 3 profiles removed')


def windows():
    """Explicitly requested only. Two blank private windows open and close successively."""
    with tempfile.TemporaryDirectory(dir=f.tmp, prefix='ui-') as tmp:
        folder = Path(tmp).resolve()
        tool = folder/'window-test'
        files = [p for p in sorted((f.root/'Sources').glob('*.swift')) if p.name not in ('App.swift','Migration.swift')]
        sp.run(['xcrun','swiftc','-swift-version','5','-whole-module-optimization','-parse-as-library',
                f.root/'Helper/Gate.swift',f.root/'Helper/SplitDNS.swift',*files,f.root/'Tests/BrowserWindowTest.swift','-o',tool],check=True)
        for name in ['--launched','--immediate']:
            with socket.socket() as reserved:
                reserved.bind((f.host,0))
                proxy = reserved.getsockname()[1]
                api = f.free_port()
            sp.run([tool,f.core.parents[2],folder/name,str(proxy),str(api),name],
                   check=True,timeout=30,env={**os.environ,'TMPDIR':str(folder)})


if __name__ == '__main__':
    check()
    if sys.argv[2:] == ['--window']:
        windows()
