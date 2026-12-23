"""Exercise the generated install script in a user-owned temporary directory, without launchctl."""
from pathlib import Path
import os, subprocess as sp, sys, tempfile, shlex
if os.geteuid()==0: sys.exit("test must run unprivileged")
os.umask(0o077)
tmp=Path(os.environ.get("SINGBAR_TMP",Path.cwd()/"build/tests")).resolve()
tmp.mkdir(parents=True,exist_ok=True)
with tempfile.TemporaryDirectory(dir=tmp,prefix="installer test ") as name:
    base=Path(name)
    quoted=shlex.quote(name)
    helper=base/'Helpers'
    helper.mkdir()
    for item in ['SingTunnel','SingBarCore']:
        (helper/item).write_text('#!/bin/sh\nexit 13\n')
        (helper/item).chmod(0o700)
    stub=base/'fake-launchctl'
    stub.write_text(f'''#!/bin/sh
set -e
case "$1" in
  print) test -f {quoted}/loaded ;;
  bootout) /bin/rm {quoted}/loaded ;;
  bootstrap) /usr/bin/touch {quoted}/loaded ;;
  *) exit 1 ;;
esac
''')
    stub.chmod(0o700)
    code=base/'Generate.swift'
    code.write_text('''import Foundation
@main enum Generate {
    static func main() throws {
        let root = URL(fileURLWithPath:CommandLine.arguments[1])
        let store = Store(root:root,bin:root)
        print(try Tunnel.command(store:store,uninstall:false))
    }
}
''')
    sp.run(['swiftc','-parse-as-library','Sources/Storage.swift','Sources/Tunnel.swift','Helper/Gate.swift','Helper/SplitDNS.swift',code,'-o',base/'gen'],check=True)
    # The generated command wraps the install script in a second shell.
    # Substitute paths in that script before quoting the outer command.
    args = shlex.split(sp.check_output([base/'gen',base],text=True))
    assert args[:-1] == ['/usr/bin/env','-i','PATH=/usr/bin:/bin:/usr/sbin:/sbin','/bin/sh','-c']
    command=args[-1]
    command=command.replace('/bin/launchctl',shlex.quote(str(stub))).replace('/Library/PrivilegedHelperTools',quoted)
    command=command.replace('/Library/LaunchDaemons',quoted).replace('/usr/sbin/chown root:wheel','/usr/bin/true')
    command=command.replace('/usr/bin/install -o root -g wheel','/usr/bin/install')
    command=command.replace('= 0 ] && [ -f "$d/owner"',f'= {os.getuid()} ] && [ -f "$d/owner"')
    if any(s in command for s in ['/bin/launchctl','/Library/PrivilegedHelperTools','/Library/LaunchDaemons']):
        sys.exit("unisolated path")
    d=base/'com.mereith.SingBar'
    job=base/'com.mereith.SingBar.tun.plist'
    loaded=base/'loaded'
    d.mkdir()
    (d/'owner').write_text(f'{os.getuid()}-0')
    (d/'previous').write_text('previous')
    job.write_text('original')
    for enabled in [False,True]:
        if enabled: loaded.touch()
        r=sp.run([*args[:-1],command],timeout=10)
        # The staged helper deliberately fails after launchd registration.
        assert r.returncode==13, r.returncode
        assert (d/'previous').read_text()=='previous' and job.read_text()=='original'
        assert loaded.exists()==enabled and not list(base.glob('.SingBar.*'))
        print("installer rollback preserved original files and job loaded =",enabled)
