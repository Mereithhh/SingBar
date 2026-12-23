"""Same-host core comparison using only loopback sockets and generated data."""
from concurrent.futures import ThreadPoolExecutor
from contextlib import contextmanager
from pathlib import Path
from statistics import median
from time import perf_counter as clock
import http.client, json, os, re, secrets, socket, socketserver, struct
import subprocess as sp, sys, tempfile, threading

os.umask(0o077)
root = Path(__file__).resolve().parents[1]
build = Path(os.environ.get('SINGBAR_BUILD',root/'build'))
tmp = Path(os.environ.get('SINGBAR_TMP',build/'tests'))
core = (Path(sys.argv[1]).resolve() if len(sys.argv)>1 else build/'SingBar.app')/'Contents/Helpers/SingBarCore'
mihomo = Path('/Applications/Clash Verge.app/Contents/MacOS/verge-mihomo')
host = '127.0.0.1'
method = 'aes-128-gcm'
password, token = secrets.token_urlsafe(24), secrets.token_urlsafe(32)
chunk = b'm' * 262144
total = 16 * 1048576
def free_port():
    with socket.socket() as sock:
        sock.bind((host,0))
        return sock.getsockname()[1]

class Origin(socketserver.BaseRequestHandler):
    def handle(self):
        self.request.settimeout(10)
        try:
            while True:
                request = self.request.recv(1)
                if not request: return
                if request == b'p':
                    self.request.sendall(b'P')
                elif request == b'b':
                    for _ in range(total//len(chunk)):
                        self.request.sendall(chunk)
                    return
                else: return
        except (OSError, TimeoutError): return

class Server(socketserver.ThreadingTCPServer):
    daemon_threads = True
    request_queue_size = 64

def config(port,api,ss,matched,find=False):
    route = {'find_process':find,'rules':[{'port':[matched],'outbound':'via-ss'}],'final':'direct'}
    return {'log':{'level':'error'},'route':route,
            'inbounds':[{'type':'mixed','listen':host,'listen_port':port,'tag':'mixed-in'}],
            'outbounds':[{'type':'direct','tag':'direct'},
                         {'type':'shadowsocks','tag':'via-ss','server':host,'server_port':ss,
                          'method':method,'password':password}],
            'experimental':{'clash_api':{'external_controller':f'{host}:{api}','secret':token}}}

def clash(port,api,ss,matched):
    return {'mixed-port':port,'allow-lan':False,'bind-address':host,'log-level':'error','mode':'rule',
            'external-controller':f'{host}:{api}','secret':token,'find-process-mode':'off',
            'profile':{'store-selected':False},'dns':{'enable':False},'tun':{'enable':False},
            'geo-auto-update':False,'proxies':[{'type':'ss','name':'via-ss','server':host,
                'port':ss,'cipher':method,'password':password}],
            'rules':[f'DST-PORT,{matched},via-ss','MATCH,DIRECT']}

def converted(folder, port, api, ss, matched):
    profile = clash(port,api,ss,matched)
    # Exercise the same bundled converter used by the GUI. Only substitute
    # ephemeral loopback ports and an isolated controller for test assertion.
    sync = core.parents[1]/'Resources/sync.rb'
    result = sp.run(['/usr/bin/ruby','--disable-gems',sync,core,folder,'--stdin','auto'],
                    input=json.dumps(profile),capture_output=True,text=True,timeout=12)
    assert result.returncode == 0, result.stdout
    cfg = json.loads((folder/result.stdout.strip()/'profile.json').read_bytes())
    cfg['inbounds'] = [cfg['inbounds'][1]]
    cfg['inbounds'][0]['listen_port'] = port
    cfg['experimental']['clash_api'].update(external_controller=f'{host}:{api}',secret=token)
    assert cfg['route']['final'] == 'DIRECT'
    assert cfg['route']['rules'][-1] == {'port':matched,'outbound':'via-ss'}
    return cfg

def connections(port):
    client = http.client.HTTPConnection(host,port,timeout=3)
    try:
        client.request('GET','/connections',headers={'Authorization':'Bearer '+token})
        response = client.getresponse()
        assert response.status == 200
        return json.loads(response.read())['connections'] or []
    finally: client.close()

def read(sock,size):
    # A timeout socket can deliver part of a SOCKS reply before the rest arrives.
    result = b''
    while len(result) < size:
        part = sock.recv(size-len(result))
        if not part: raise EOFError('connection closed before the full reply')
        result += part
    return result

def connect(proxy,destination):
    sock = socket.create_connection((host,proxy),timeout=6)
    try:
        sock.setsockopt(socket.IPPROTO_TCP,socket.TCP_NODELAY,1)
        sock.sendall(b'\x05\x01\x00')
        assert read(sock,2)==b'\x05\x00'
        sock.sendall(b'\x05\x01\x00\x01'+socket.inet_aton(host)+struct.pack('!H',destination))
        ans = read(sock,4)
        assert ans[:2]==b'\x05\x00'
        read(sock,{1:4,4:16}[ans[3]]+2)
        return sock
    except BaseException:
        sock.close()
        raise

def echo(s):
    s.sendall(b'p')
    assert read(s,1)==b'P'

def bulk(s):
    s.sendall(b'b')
    for _ in range(total//len(chunk)):
        data = bytearray(len(chunk))
        pos = 0
        while pos<len(data):
            n = s.recv_into(memoryview(data)[pos:])
            if not n: raise RuntimeError('incomplete stream')
            pos += n
        assert data == chunk

@contextmanager
def launch(folder,name,cfg):
    box = folder/name
    box.mkdir(exist_ok=True)
    path = box/('config.yaml' if name=='mihomo' else 'config.json')
    path.write_text(json.dumps(cfg))
    command = [mihomo,'-d',box,'-f',path] if name=='mihomo' else [core,'run','-c',path]
    start = clock()
    with sp.Popen(command,cwd=box,env={'PATH':'/usr/bin:/bin','HOME':str(box)},
                  stdout=sp.DEVNULL,stderr=sp.DEVNULL) as proc:
        try: yield proc,start
        finally:
            proc.terminate()
            try: proc.wait(timeout=5)
            except sp.TimeoutExpired: proc.kill(); proc.wait()

def cpu(proc):
    raw=sp.check_output(['ps','-p',str(proc.pid),'-o','time='],text=True).strip().split(':')
    return sum(float(t)*60**i for i,t in enumerate(reversed(raw)))

def footprint(proc):
    vm=sp.check_output(['vmmap','-summary',str(proc.pid)],text=True,stderr=sp.DEVNULL)
    m=re.search(r'Physical footprint:\s+([0-9.]+)([KMG])',vm)
    return float(m[1])*{'K':1/1024,'M':1,'G':1024}[m[2]]

def ready(proc,start,request):
    # A listening socket can precede a usable route. Count these failed
    # probes and include their latency. Timed transfers are never retried.
    early_closes = 0
    while True:
        try:
            request()
            return round((clock()-start)*1000,2), early_closes
        except (OSError, EOFError) as exc:
            if isinstance(exc, EOFError): early_closes += 1
            if proc.poll() is not None or clock()-start>6: raise RuntimeError('core did not become ready')
            threading.Event().wait(.002)

def exercise(proxy,dest,api,relay,encrypted):
    def single():
        start=clock()
        with connect(proxy,dest) as sock: echo(sock)
        return (clock()-start)*1000
    with connect(proxy,dest) as sock:
        echo(sock)
        rows=[r for r in connections(api) if int(r['metadata']['sourcePort'])==sock.getsockname()[1]]
        assert len(rows)==1 and ('via-ss' in rows[0]['chains']) == encrypted
        assert any(int(row['metadata']['destinationPort'])==dest for row in connections(relay)) == encrypted
        meta=rows[0]['metadata']
        app=bool(meta.get('processPath') or meta.get('process'))
        reused=[]
        for _ in range(200):
            start=clock()
            echo(sock)
            reused.append((clock()-start)*1000)
    short=[single() for _ in range(100)]
    with ThreadPoolExecutor(max_workers=4) as pool:
        def large(_):
            with connect(proxy,dest) as sock: bulk(sock)
        start=clock()
        list(pool.map(large,range(4)))
        throughput=4*total/1048576/(clock()-start)
    return {'fresh_ms':median(short),'p95_ms':sorted(short)[94],'reuse_ms':median(reused),
            'MiB_s':throughput,'app':int(app)}

def run():
    tmp.mkdir(parents=True,exist_ok=True)
    with tempfile.TemporaryDirectory(dir=tmp,prefix='forward-') as tmpdir, \
         Server((host,0),Origin) as direct, Server((host,0),Origin) as target:
        folder=Path(tmpdir)
        for server in (direct,target):
            threading.Thread(target=server.serve_forever,daemon=True).start()
        plain,secure=direct.server_address[1],target.server_address[1]
        ports=set()
        while len(ports)<4: ports.add(free_port())
        port,api,ss,relay=ports
        relay_config={'log':{'level':'error'},'inbounds':[{'type':'shadowsocks','listen':host,
            'listen_port':ss,'network':'tcp','method':method,'password':password}],
            'outbounds':[{'type':'direct','tag':'direct'}],
            'experimental':{'clash_api':{'external_controller':f'{host}:{relay}','secret':token}}}
        variants={'sing-box':config(port,api,ss,secure),
                  'find-process':config(port,api,ss,secure,True),
                  'mihomo':clash(port,api,ss,secure)}
        results={key:[] for key in variants}
        with launch(folder,'relay',relay_config) as (svc,begin):
            ready(svc,begin,lambda:connections(relay))
            for i in range(3):
                order=list(variants)
                for name in order[i:]+order[:i]:
                    with launch(folder,name,variants[name]) as (proc,start):
                        def warm():
                            with connect(port,plain) as sock: echo(sock)
                        elapsed, closed = ready(proc,start,warm)
                        values={'startup_ms':elapsed,'startup_early_closes':closed}
                        mark=cpu(proc)
                        for encrypted in ([True,False] if i%2 else [False,True]):
                            data=exercise(port,secure if encrypted else plain,api,relay,encrypted)
                            values.update({('ss_' if encrypted else 'direct_')+k:v for k,v in data.items()})
                        values.update(cpu_s=cpu(proc)-mark,footprint_MiB=footprint(proc))
                        results[name].append(values)
                        print('round',i+1,name,{k:round(v,4) for k,v in values.items()},flush=True)
        for name,runs in results.items():
            print('median',name,{k:round(median(row[k] for row in runs),4) for k in runs[0]})
        direct.shutdown();target.shutdown()
if __name__=='__main__': run()
