"""Exercise private aliases without a real tunnel, DNS service or tailnet."""
from pathlib import Path
import json, socket, socketserver, struct, subprocess, tempfile, threading

import forward as f


class DNS(socketserver.BaseRequestHandler):
    def handle(self):
        query, transport = self.request
        i = 12
        while query[i]:
            i += query[i] + 1
        self.server.names.append(query[12:i+1])
        addresses = self.server.addresses
        reply = query[:2] + struct.pack('!HHHHH', 0x8180 if addresses else 0x8183, 1, len(addresses), 0, 0)
        reply += query[12:i+5]
        for addr in addresses:
            reply += b'\xc0\x0c' + struct.pack('!HHIH', 1, 1, 0, 4) + socket.inet_aton(addr)
        transport.sendto(reply, self.client_address)


class Capture(socketserver.BaseRequestHandler):
    # Record the actual SOCKS destination and echo a byte, never dial it.
    def handle(self):
        s = self.request
        s.settimeout(4)
        assert f.read(s, 3) == b'\x05\x01\x00'
        s.sendall(b'\x05\x00')
        header = f.read(s, 4)
        kind = header[-1]
        addr = socket.inet_ntoa(f.read(s, 4)) if kind == 1 else f.read(s, f.read(s, 1)[0]).decode()
        port = struct.unpack('!H', f.read(s, 2))[0]
        self.server.targets.append((addr, port))
        s.sendall(b'\x05\x00\x00\x01'+bytes(6))
        s.sendall(f.read(s, 1))


def fixture():
    data = f.config(7897,19097,61234,1)
    data['inbounds'].insert(0, {'type':'tun'})
    data['route'] = {'default_domain_resolver':'mesh','final':'via-ss','rule_set':[], 'rules':[
        {'protocol':['dns'],'action':'hijack-dns'},
        {'domain':['build'],'action':'route-options','override_address':'100.70.0.1'},
        {'domain_suffix':['mesh.example'],'outbound':'via-ss'},
        {'ip_cidr':['100.70.0.0/16'],'outbound':'via-ss'}]}
    data['dns'] = {'servers':[
        {'type':'hosts','tag':'tailnet-hosts','predefined':{'build':['100.70.0.1']}},
        {'type':'udp','tag':'mesh','server':'100.100.100.100','detour':'via-ss'}],
        'rules':[{'domain':['build'],'server':'tailnet-hosts'},
                 {'domain_suffix':['mesh.example'],'server':'mesh'}],'final':'mesh'}
    data['experimental']['clash_api'].update(secret='a'*72,default_mode='rule')
    return data


def request(port, http, name='build'):
    with socket.create_connection((f.host,port),3) as s:
        if http:
            s.sendall(f'CONNECT {name}:2222 HTTP/1.1\r\nHost: {name}:2222\r\n\r\n'.encode())
            header = b''
            while not header.endswith(b'\r\n\r\n') and len(header)<4096:
                header += f.read(s,1)
            if b' 200 ' not in header: return False
        else:
            s.sendall(b'\x05\x01\x00')
            assert f.read(s,2) == b'\x05\x00'
            s.sendall(b'\x05\x01\x00\x03'+bytes([len(name)])+name.encode()+struct.pack('!H',2222))
            if f.read(s,10)[1]!=0: return False
        s.sendall(b'P')
        return f.read(s,1)==b'P'


def exercise(tmp, resolver, gateway):
    path = tmp/'raw.json'
    path.write_text(json.dumps(fixture()))
    exe = tmp/'prepare'
    subprocess.run(['xcrun','swiftc','-parse-as-library','Helper/Gate.swift','Helper/SplitDNS.swift',
                    'Tests/TailnetTest.swift','-o',exe],check=True)
    subprocess.run([exe,path],check=True)
    for mode in ('system','tun'):
        subprocess.run([f.core,'check','-c',tmp/(mode+'.json')],cwd=tmp,check=True)
    cfg = json.loads(path.read_text())
    # Only the transport endpoints change after the real gate and compiler.
    cfg['dns']['servers'][1] = {'type':'udp','tag':'mesh','server':f.host,'server_port':resolver.server_address[1]}
    cfg['dns']['disable_cache'] = True
    cfg['outbounds'] = [{'type':'socks','tag':'via-ss','server':f.host,'server_port':gateway.server_address[1]}]
    cfg['inbounds'].pop(0)
    port, api = f.free_port(), f.free_port()
    cfg['inbounds'][0]['listen_port']=port
    cfg['experimental']['clash_api'].update(secret=f.token,external_controller=f'{f.host}:{api}')
    resolver.names, gateway.targets = [], []
    with f.launch(tmp,'dynamic',cfg) as (proc,start):
        f.ready(proc,start,lambda:f.connections(api))
        for http,address in [(False,'100.70.0.22'),(True,'100.70.0.23')]:
            resolver.addresses = [address]
            assert request(port,http)
            assert gateway.targets[-1] == (address,2222),gateway.targets
        for invalid in [[],['192.0.2.1'],['100.71.0.1'],['100.70.0.24','127.0.0.1']]:
            resolver.addresses = invalid
            try: ok = request(port,False)
            except (OSError, EOFError): ok = False
            assert not ok and len(gateway.targets)==2, gateway.targets
        assert len(resolver.names)>=6 and set(resolver.names)=={b'\x05build\x04mesh\x07example\x00'},resolver.names
        # A caller already using a domain should still send it unchanged
        # to the upstream proxy, even when the private resolver is failing.
        count = len(resolver.names)
        for name in ('build.mesh.example','unlisted.mesh.example','ordinary.example'):
            assert request(port,False,name)
            assert gateway.targets[-1] == (name,2222)
        assert len(resolver.names)==count
        resolver.addresses = ['100.70.0.25']
        assert request(port,False,'build.mesh.example.')
        assert gateway.targets[-1] == ('100.70.0.25',2222)
    print('MagicDNS: two changed addresses, SOCKS and CONNECT, failed and out-of-range answers blocked')


if __name__=='__main__':
    f.tmp.mkdir(parents=True,exist_ok=True)
    with tempfile.TemporaryDirectory(dir=f.tmp) as tmp, socketserver.UDPServer((f.host,0),DNS) as resolver, \
         f.Server((f.host,0),Capture) as gateway:
        for server in (resolver,gateway):
            threading.Thread(target=server.serve_forever,daemon=True).start()
        exercise(Path(tmp),resolver,gateway)
