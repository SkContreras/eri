import video_benchmark as b
import shutil
from types import SimpleNamespace
import os
from pathlib import Path
import tempfile
from concurrent.futures import ThreadPoolExecutor
from subprocess import run
cfg=SimpleNamespace(seconds=0.4,width=224,height=128,hwdec="no",vram=False,motion=False,reference=None)
base=Path("video-results").resolve()
base.mkdir(exist_ok=True)
def measure(pair):
    kind,cmd=pair
    folder=base/kind
    folder.mkdir()
    b.fixture(folder,cfg,336,192)
    codec=kind.split('-')[0]
    enc={'intra':['-c:v','libx264','-g','1','-bf','0','-preset','veryfast','-crf','16'],'ffv':['-c:v','ffv1'],'raw':['-c:v','rawvideo']}.get(codec)
    if enc:
        b.ffmpeg(folder,'-i','test.mkv','-map','0:v','-map','0:a',*enc,'-c:a','copy','new.mkv')
        (folder/'new.mkv').replace(folder/'test.mkv')
    log=b.run(['xvfb-run','-a','mpv','--no-config','--load-scripts=no','--no-osc','--no-border','--title=SameeriVideoProbe','--no-sub','--msg-level=statusline=no','--osd-level=0','--ao=null','--vo=gpu','--gpu-api=opengl','--gpu-sw=yes','--hwdec=no','--geometry=336x192','--hidpi-window-scale=no','--script='+str(b.HERE/'video_probe.lua'),*cmd,'test.mkv'],folder,50,dict(os.environ,ERI_BENCH_SECONDS='0.4'))
    (folder/'log.txt').write_text(log)
    (folder/'test.mkv').unlink()
    print(kind,log[-300:],flush=True)
    for key in ['video','window','result']:
        if not (folder/(key+'.png')).is_file(): continue
        out=b.ffmpeg(folder,'-i',key+'.png','-i','target.png','-filter_complex','[0:v]scale=336:192,format=yuv444p[a];[1:v]format=yuv444p[b];[a][b]ssim','-f','null','-')
        print(kind,key,out.split('All:')[-1][:8],flush=True)
cases={'raw':[], 'ffv':[], 'intra':[], 'h264':['--vd-lavc-threads=1'], 'baseline':[]}
for kind,flags in cases.items():
    for i in range(4):
        try: measure((kind+'-'+str(i),flags))
        except Exception as e: print(kind,str(e)[:240],flush=True)
