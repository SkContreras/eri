"""Collect Flutter profile data through the VM service used by DevTools."""
from pathlib import Path
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from PIL import Image,ImageDraw
import collections, hashlib, io, json, os, re, shutil, signal, subprocess
import tempfile, threading, time, urllib.request, urllib.parse, websocket, sys, gzip

def poster(width,n):
    h=width*3//2
    img=Image.new('RGB',(width,h),(35+n*5,45+n,119+n))
    pen=ImageDraw.Draw(img)
    for i in range(20):
        x=width*(i+1)//24
        pen.rectangle([x,x//2,x+width//12,x//2+h//3],fill=(i*10,n*8,55+i))
    handle=io.BytesIO()
    img.save(handle,'JPEG',quality=88)
    return handle.getvalue()

def serve(width):
    imgs={f'/{i}.jpg':poster(width,i) for i in range(24)}
    imgs['/scene.webp']=Path('assets/images/scene-example.webp').read_bytes()
    class Handler(BaseHTTPRequestHandler):
        def log_message(self,*a): pass
        def do_GET(self):
            if self.path not in imgs: return self.send_error(404)
            data=imgs[self.path]
            self.send_response(200)
            self.send_header('Content-Type','image/webp' if self.path.endswith('.webp') else 'image/jpeg')
            self.send_header('Content-Length',str(len(data)))
            self.end_headers()
            self.wfile.write(data)
            self.server.hits+=1
    server=ThreadingHTTPServer(('127.0.0.1',0),Handler)
    server.hits=0
    threading.Thread(target=server.serve_forever,daemon=True).start()
    return server

def wait_for(check,proc,timeout):
    until=time.monotonic()+timeout
    while time.monotonic()<until:
        if value:=check(): return value
        if proc.poll()!=None: raise RuntimeError(f'Flutter exited {proc.returncode}')
        time.sleep(.25)
    raise TimeoutError('Timed out waiting for Flutter')

class Service:
    def __init__(self,url):
        uri=urllib.parse.urlparse(url)
        if uri.hostname not in ['localhost','127.0.0.1','::1']: raise ValueError('Expected local VM')
        self.socket=websocket.create_connection('ws://'+uri.netloc+uri.path.rstrip('/')+'/ws',
                                                timeout=30,suppress_origin=True)
        self.seq=0
    def rpc(self,method,**params):
        self.seq+=1
        self.socket.send(json.dumps(dict(jsonrpc='2.0',id=self.seq,method=method,params=params)))
        while True:
            msg=json.loads(self.socket.recv())
            if msg.get('id')!=self.seq: continue
            if 'error' in msg: raise RuntimeError((method,msg['error']))
            return msg['result']

def run(width):
    out=Path('measurements')/str(width)
    out.mkdir(parents=True,exist_ok=True)
    server=serve(width)
    temp=Path(tempfile.mkdtemp(prefix='eri-profile-'))
    for folder in ['cache','config','data','state','documents']:
        (temp/folder).mkdir()
    (temp/'fixture').touch()
    (temp/'config/user-dirs.dirs').write_text(f'XDG_DOCUMENTS_DIR="{temp}/documents"\n')
    env=dict(os.environ, ERI_PROBE_ROOT=str(temp), ERI_CAPTURE='1', ERI_LANGUAGE='es' if width==256 else 'en', ERI_POSTER_PORT=str(server.server_port),
        GDK_BACKEND='x11', LIBGL_ALWAYS_SOFTWARE='1',NO_PROXY='localhost,127.0.0.1',
        no_proxy='localhost,127.0.0.1',XDG_CONFIG_HOME=str(temp/'config'),
        XDG_CACHE_HOME=str(temp/'cache'),XDG_STATE_HOME=str(temp/'state'),
        XDG_DATA_HOME=str(temp/'data'),GDK_SCALE='1')
    for key in ['SAMEERI_X11_RENDERER','SAMEERI_X11_UI_THREAD']: env.pop(key,None)
    print('Profile on X11 using a new temporary library, input width',width,flush=True)
    log=temp/'flutter.log'
    def read(): return log.read_text(errors='replace')
    def local_url(name):
        match=re.search(name+r'[^\n]*?available at:\s*(http://[^\s\x1b]+)',read())
        return match.group(1) if match else None
    with log.open('w') as fd:
        proc=subprocess.Popen(['flutter','run','--profile','-d','linux','--no-pub','--devtools'],
            env=env,stdin=subprocess.PIPE,stdout=fd,stderr=subprocess.STDOUT,start_new_session=True)
    try:
        uri=wait_for(lambda:local_url('Dart VM Service'),proc,630)
        client=Service(uri)
        vm=client.rpc('getVM')
        iso=next((i for i in vm['isolates'] if 'main' in i['name']),vm['isolates'][0])['id']
        print('VM version',vm['version'],flush=True)
        wait_for(lambda:'starting interface' in read(),proc,80)
        dev=local_url('Flutter DevTools')
        if dev and urllib.parse.urlparse(dev).hostname in ['localhost','127.0.0.1','::1']:
            try:
                with urllib.request.urlopen(dev,timeout=5) as r:
                    print('DevTools HTTP',r.status,flush=True)
            except Exception as error: print('DevTools HTTP',type(error).__name__)
        flags=client.rpc('getVMTimelineFlags')
        streams=[s for s in ['Dart','Embedder','GC'] if s in flags['availableStreams']]
        client.rpc('setVMTimelineFlags',recordedStreams=streams)
        print('Timeline',client.rpc('getVMTimelineFlags')['recordedStreams'],flush=True)
        client.rpc('clearVMTimeline')
        memory=[]
        ts=client.rpc('getVMTimelineMicros')['timestamp']
        (temp/'go').touch()
        began=time.monotonic()
        while not (temp/'done').exists():
            if time.monotonic()-began > 110 or proc.poll()!=None: raise RuntimeError('Probe incomplete')
            memory.append(dict(t=client.rpc('getVMTimelineMicros')['timestamp'],
                               **client.rpc('getMemoryUsage',isolateId=iso)))
            time.sleep(.45)
        if (temp/'done').read_text()!='ok': raise RuntimeError('Probe reported an error')
        data=json.loads((temp/'metrics.json').read_text())
        data.update(dict(httpRequests=server.hits,vmMemory=memory,sourceWidth=width))
        (out/'metrics.json').write_text(json.dumps(data,indent=1))
        trace=client.rpc('getVMTimeline')
        events=trace['traceEvents']
        marks=[e['name'] for e in events if e.get('name','').startswith('ERI.')]
        print('Trace events',len(events),'markers',len(marks),'FrameTiming',len(data['frames']),
              'HTTP requests',server.hits,flush=True)
        with gzip.open(out/'timeline.json.gz','wt') as fd: json.dump(trace,fd)
        client.socket.close()
        for s in data['samples']:
            a=s['after']
            print(s['target'],s.get('cycle',''),a['cacheBytes'],a['live'],a['counts'])
        print('Image handle sizes',a['imageHandles'])
        assert data['profile'] and len(data['samples'])==14
        assert len(data['frames'])>12 and len(marks)>0 and server.hits
        if env['ERI_CAPTURE']=='1':
            (temp/'capture').touch()
            wait_for(lambda:(temp/'captured').exists() or (temp/'done').read_text()=='error',proc,100)
            images=list(temp.glob('*.png'))
            for path in images: shutil.copy(path,out/path.name)
            print('Screenshots after profiling',len(images))
            assert len(images)==9
            print((temp/'check.json').read_text())
            shutil.copy(temp/'check.json',out/'check.json')
        if 'Flutter error:' in read() or 'startup failed:' in read(): raise RuntimeError('Flutter reported an error')
    finally:
        if proc.poll()==None:
            try:
                proc.stdin.write(b'q\n'); proc.stdin.flush(); proc.wait(12)
            except (BrokenPipeError,subprocess.TimeoutExpired):
                try: os.killpg(proc.pid,signal.SIGTERM)
                except ProcessLookupError: pass
        server.shutdown()
        raw=read()
        clean=re.sub(r'https?://\S+','<url>',raw)
        print('\n'.join(s for s in clean.splitlines() if 'ERI X11' in s))
        if sys.exc_info()[0]:
            print(clean[-7000:])
        shutil.rmtree(temp,ignore_errors=True)

if __name__=='__main__':
    for size in [800,256]: run(size)
