"""Assert the actual first hop. Both candidates end at a loopback TCP listener."""
import ipaddress, json, os, select, shutil, socket, struct, subprocess, tempfile
from pathlib import Path
from forward import clash, core, free_port, host, launch, mihomo, read, ready, tmp


def rules(first, last):
    profile = clash(free_port(), free_port(), first, 443)
    profile['proxies'].append(dict(profile['proxies'][0], name='other', port=last))
    profile['rule-providers'] = {
        'sites': {'type':'inline','behavior':'domain','payload':[
            'exact.test','+.family.test','.child.test','*.star.test']},
        'addresses': {'type':'inline','behavior':'ipcidr','payload':[
            '192.0.2.0/24','2001:db8:1::/48']},
        'mixed': {'type':'inline','behavior':'classical','payload':[
            'DOMAIN,single.test','DOMAIN-SUFFIX,group.test','DOMAIN-KEYWORD,needle','DST-PORT,8443']},
        'deny': {'type':'inline','behavior':'domain','payload':['blocked.test']}
    }
    profile['rules'] = ['DOMAIN,except.family.test,other','RULE-SET,sites,via-ss',
                        'RULE-SET,addresses,via-ss,no-resolve','RULE-SET,mixed,via-ss',
                        'RULE-SET,deny,REJECT','RULE-SET,sites,other','MATCH,other']
    return profile


def convert(profile, directory):
    script = core.parents[1]/'Resources/sync.rb'
    result = subprocess.run(['/usr/bin/ruby','--disable-gems',script,core,directory,'--stdin','auto'],
                            input=json.dumps(profile),capture_output=True,text=True,timeout=15)
    assert result.returncode == 0, result.stdout
    snap = directory/result.stdout.strip()
    cfg = json.loads((snap/'profile.json').read_bytes())
    assert json.loads((snap/'meta.json').read_bytes())['ruleSets']=={'count':4,'entries':11,'remote':0}
    assert len(cfg['route']['rule_set']) == 4
    (directory/'sing-box').mkdir()
    for i in range(4):
        shutil.copy(snap/f'rules-{i}.srs',directory/'sing-box')
    cfg['inbounds'] = [dict(cfg['inbounds'][1],listen_port=profile['mixed-port'])]
    cfg.pop('experimental')
    return cfg


def route(port, listeners, target, destination):
    try:
        ip = ipaddress.ip_address(target)
        address = (b'\x01' if ip.version == 4 else b'\x04') + ip.packed
    except ValueError:
        address = b'\x03'+bytes([len(target)])+target.encode()
    with socket.create_connection((host,port),timeout=4) as sock:
        sock.sendall(b'\x05\x01\x00')
        assert read(sock,2)==b'\x05\x00'
        sock.sendall(b'\x05\x01\x00'+address+struct.pack('!H',destination)+b'test payload\r\n')
        while True:
            readable,_,_ = select.select([*listeners,sock],[],[],5)
            assert readable, f'timed out for {target}'
            for listener,name in listeners.items():
                if listener in readable:
                    conn,_ = listener.accept()
                    with conn:
                        conn.settimeout(4)
                        assert conn.recv(64)
                    return name
            try:
                if not sock.recv(1024): return 'reject'
            except ConnectionResetError:
                return 'reject'


def run():
    cases = [('exact.test',443,'first'),('sub.exact.test',443,'last'),
             ('family.test',443,'first'),('a.b.family.test',443,'first'),
             ('except.family.test',443,'last'),('child.test',443,'last'),
             ('a.child.test',443,'first'),('a.b.child.test',443,'first'),
             ('star.test',443,'last'),('a.star.test',443,'first'),('a.b.star.test',443,'last'),
             ('a.starXtest',443,'last'),('a.STAR.test',443,'first'),
             ('192.0.2.15',443,'first'),('192.0.3.1',443,'last'),
             ('2001:db8:1::1',443,'first'),('2001:db8:2::1',443,'last'),
             ('single.test',443,'first'),('sub.single.test',443,'last'),
             ('group.test',443,'first'),('x.group.test',443,'first'),
             ('findneedle.test',443,'first'),('port.test',8443,'first'),
             ('blocked.test',443,'reject'),('fallback.test',443,'last')]
    tmp.mkdir(parents=True,exist_ok=True)
    with tempfile.TemporaryDirectory(dir=tmp) as base,socket.socket() as first,socket.socket() as last:
        directory = Path(base).resolve()
        listeners = {first:'first',last:'last'}
        for s in listeners:
            s.bind((host,0))
            s.listen()
        profile = rules(first.getsockname()[1],last.getsockname()[1])
        configs = {'sing-box':convert(profile,directory)}
        if os.getenv('SINGBAR_COMPARE_MIHOMO')=='1':
            assert mihomo.is_file()
            configs['mihomo'] = profile
        for engine, config in configs.items():
            with launch(directory,engine,config) as (process,start):
                port = profile['mixed-port']
                # Mihomo can open its listener before it installs the rules.
                # Wait for a real forwarded request before scoring the cases.
                def warmup():
                    if route(port,listeners,'warmup.test',443) != 'last':
                        raise EOFError()
                ready(process,start,warmup)
                for target,dest,wanted in cases:
                    actual = route(port,listeners,target,dest)
                    assert actual == wanted, (engine,target,wanted,actual)
                print(f'{engine} rule-set routing: {len(cases)} cases passed')


if __name__ == '__main__': run()
