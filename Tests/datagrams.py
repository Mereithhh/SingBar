"""Test local SOCKS5 UDP routing with a real encrypted relay, without TUN."""
from pathlib import Path
import secrets, socket, socketserver, struct, tempfile, threading
from forward import converted, connections, free_port, host, launch, method, password, read, ready, tmp, token
from forward import Server, Origin, connect, echo, bulk

class Echo(socketserver.BaseRequestHandler):
    def handle(self):
        data, transport = self.request
        transport.sendto(data[::-1],self.client_address)

def check(proxy,destination,api,relay,encrypted):
    with socket.create_connection((host,proxy),timeout=4) as tcp, \
         socket.socket(socket.AF_INET,socket.SOCK_DGRAM) as udp:
        udp.bind((host,0))
        udp.settimeout(3)
        tcp.sendall(b'\x05\x01\x00')
        assert read(tcp,2)==b'\x05\x00'
        tcp.sendall(b'\x05\x03\x00\x01'+socket.inet_aton(host)+struct.pack('!H',udp.getsockname()[1]))
        assert read(tcp,4)==b'\x05\x00\x00\x01'
        assert socket.inet_ntoa(read(tcp,4)) in (host,'0.0.0.0')
        udp.connect((host,struct.unpack('!H',read(tcp,2))[0]))
        header=b'\x00\x00\x00\x01'+socket.inet_aton(host)+struct.pack('!H',destination)
        for size in (1,52,512,1200):
            payload=secrets.token_bytes(size)
            udp.send(header+payload)
            assert udp.recv(2048)==header+payload[::-1]
        def matches(row):
            m=row['metadata']
            return m['network']=='udp' and int(m['destinationPort'])==destination
        flows=[row for row in connections(api) if matches(row)]
        assert len(flows)==1 and ('via-ss' in flows[0]['chains'])==encrypted
        assert any(matches(row) for row in connections(relay))==encrypted

def run():
    tmp.mkdir(parents=True,exist_ok=True)
    with tempfile.TemporaryDirectory(dir=tmp,prefix='datagrams-') as directory, \
         socketserver.UDPServer((host,0),Echo) as plain, socketserver.UDPServer((host,0),Echo) as secure:
        for server in (plain,secure):
            threading.Thread(target=server.serve_forever,daemon=True).start()
        folder=Path(directory)
        ports=set()
        while len(ports)<4: ports.add(free_port())
        port,api,ss,relay=ports
        cfg={'log':{'level':'error'},'inbounds':[{'type':'shadowsocks','listen':host,
            'listen_port':ss,'method':method,'password':password}],
            'outbounds':[{'type':'direct','tag':'direct'}],
            'experimental':{'clash_api':{'external_controller':f'{host}:{relay}','secret':token}}}
        with launch(folder,'relay',cfg) as (service,begin):
            ready(service,begin,lambda:connections(relay))
            with launch(folder,'client',converted(folder,port,api,ss,secure.server_address[1])) as (proc,start):
                ready(proc,start,lambda:connections(api))
                for server in (plain,secure):
                    check(port,server.server_address[1],api,relay,server is secure)
                    with Server(server.server_address,Origin) as origin:
                        threading.Thread(target=origin.serve_forever,daemon=True).start()
                        with connect(port,server.server_address[1]) as sock:
                            echo(sock)
                            rows = [r for r in connections(api) if r['metadata']['network']=='tcp'
                                    and int(r['metadata']['sourcePort'])==sock.getsockname()[1]]
                            assert len(rows) == 1 and ('via-ss' in rows[0]['chains']) == (server is secure)
                            bulk(sock)
                        origin.shutdown()
        plain.shutdown()
        secure.shutdown()
        print('Converted Clash profile: direct + Shadowsocks, UDP x 8 and TCP 16 MiB x 2 OK')

if __name__=='__main__': run()
