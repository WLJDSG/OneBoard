"""Exercise proxy lease restoration against a fake networksetup, never host settings."""
import json
import os
import pathlib
import subprocess
import tempfile

ROOT = pathlib.Path(__file__).resolve().parents[2]
with tempfile.TemporaryDirectory(prefix='capture-guardian-test-') as folder:
    folder = pathlib.Path(folder)
    binary = folder/'guardian'
    subprocess.run(['nice','-n','10','xcrun','swiftc','-j','4','-D','GUARDIAN_TEST','-parse-as-library', str(ROOT/'Plugins/com.oneboard.plugin.network-capture/Runtime/CaptureProxyGuardian.swift'),'-o',str(binary)],check=True)
    fake=folder/'networksetup'
    fake.write_text('''#!/usr/bin/python3
import json,os,sys
p=os.environ['ONEBOARD_TEST_STATE'];s=json.load(open(p));a=sys.argv[1:];k='secure' if 'secure' in a[0] else 'web'
if a[0] in ('-getautoproxyurl','-getproxyautodiscovery'): print('Enabled: No');sys.exit(0)
if a[0].startswith('-get'):
 v=s[k];print('Enabled: '+('Yes' if v['enabled'] else 'No'));print('Server: '+v['server']);print('Port: '+str(v['port']));print('Authenticated Proxy Enabled: 0')
elif a[0].endswith('state'):s[k]['enabled']=a[2]=='on'
else:s[k]={'server':a[2],'port':int(a[3]),'enabled':True}
json.dump(s,open(p,'w'))
''');fake.chmod(0o755)
    state=folder/'state.json';lease=folder/'lease.json'
    original={'web':{'server':'','port':0,'enabled':False},'secure':{'server':'old.proxy','port':8080,'enabled':True}}
    env=dict(os.environ,ONEBOARD_TEST_NETWORKSETUP=str(fake),ONEBOARD_TEST_STATE=str(state))
    def start(engine_pid=None):
        p=subprocess.Popen([str(binary),'Wi-Fi','18899',str(engine_pid or os.getpid()),str(lease)],stdin=subprocess.PIPE,stdout=subprocess.PIPE,text=True,env=env)
        line=json.loads(p.stdout.readline());assert line['event']=='ready',line
        return p
    json.dump(original,state.open('w'));p=start()
    owned=json.load(state.open());assert owned['web']['server']=='127.0.0.1'
    p.stdin.close();p.wait(timeout=8)
    assert json.load(state.open())==original;assert not lease.exists()
    print('PASS host EOF restores both snapshots, including disabled empty proxy')
    p=start();changed=json.load(state.open());changed['web']={'server':'other.proxy','port':9090,'enabled':True};json.dump(changed,state.open('w'))
    p.stdin.close();p.wait(timeout=8)
    after=json.load(state.open());assert after['web']==changed['web'];assert after['secure']==original['secure'];assert lease.exists()
    print('PASS concurrent external change preserved, recovery lease retained')
    after['web']={'server':'127.0.0.1','port':18899,'enabled':True};json.dump(after,state.open('w'))
    subprocess.run([str(binary),'--recover',str(lease)],env=env,check=True,stdout=subprocess.DEVNULL)
    assert json.load(state.open())==original;assert not lease.exists()
    print('PASS abandoned lease recovery')

    # Exercise the unchanged liveness check with stdin still open. No network traffic.
    with subprocess.Popen(["/bin/cat"], stdin=subprocess.PIPE, stdout=subprocess.DEVNULL) as engine:
        p = start(engine.pid)
        try:
            assert lease.exists() and p.poll() is None
            engine.stdin.close()
            assert engine.wait(timeout=3) == 0
            assert p.wait(timeout=8) == 0
            assert json.loads(state.read_bytes()) == original and not lease.exists()
            assert json.loads(p.stdout.readline())["event"] == "restored"
        finally:
            p.stdin.close()
            p.wait(timeout=8)
    print("PASS engine exit restores both snapshots while the host is still connected")
