"""Verify byte-preserving bandwidth relay with loopback sockets, no proxy settings."""
import os,pathlib,socket,socketserver,subprocess,tempfile,threading,time
ROOT=pathlib.Path(__file__).resolve().parents[2]
class Echo(socketserver.BaseRequestHandler):
 def handle(self):
  while True:
   data=self.request.recv(16384)
   if not data:return
   self.request.sendall(data)
with tempfile.TemporaryDirectory(prefix='oneboard-bandwidth-') as folder:
 folder=pathlib.Path(folder);host=folder/'Host.swift';binary=folder/'relay'
 host.write_text('''import Foundation
@main struct Host {
 static func main() {
  let args=CommandLine.arguments
  let relay=CaptureBandwidthRelay()
  relay.start(host:"127.0.0.1",port:Int(args[1])!,enginePort:Int(args[2])!,deviceIP:"",uploadKB:128,downloadKB:64) { failure in
   print(failure ?? "READY");fflush(stdout)
  }
  _=readLine();relay.stop();Thread.sleep(forTimeInterval:0.2)
 }
}
''')
 subprocess.run(['swiftc','-module-cache-path',str(ROOT/'.build-work/network-capture-design/module-cache'),'-parse-as-library',str(ROOT/'OneBoard/Modules/NetworkCapture/Services/CaptureBandwidthRelay.swift'),str(host),'-o',str(binary)],check=True)
 server=socketserver.ThreadingTCPServer(('127.0.0.1',0),Echo);server.daemon_threads=True;threading.Thread(target=server.serve_forever,daemon=True).start()
 with socket.socket() as s:s.bind(('127.0.0.1',0));port=s.getsockname()[1]
 p=subprocess.Popen([str(binary),str(port),str(server.server_address[1])],stdin=subprocess.PIPE,stdout=subprocess.PIPE,text=True)
 try:
  assert p.stdout.readline().strip()=='READY'
  data=os.urandom(32768);received=b''
  with socket.create_connection(('127.0.0.1',port),timeout=5) as client:
   start=time.monotonic();client.sendall(data)
   while len(received)<len(data):received+=client.recv(32768)
   elapsed=time.monotonic()-start
  assert received==data;assert elapsed>=.45,elapsed
  print('PASS relay byte equality and per-connection backpressure: %.3f seconds'%elapsed)
 finally:p.stdin.close();p.wait(timeout=5);server.shutdown()
