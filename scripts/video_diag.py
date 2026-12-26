import video_benchmark as b
import shutil
from types import SimpleNamespace
import os
from pathlib import Path
import tempfile
from concurrent.futures import ThreadPoolExecutor
from subprocess import run
cfg=SimpleNamespace(seconds=1,width=224,height=128,hwdec="no",vram=False,motion=False,reference=None)
base=Path("video-results").resolve()
base.mkdir(exist_ok=True)
def measure(pair):
    kind,cmd=pair
    folder=base/kind
    folder.mkdir()
    b.fixture(folder,cfg,336,192)
    log=b.run(['xvfb-run','-a','mpv','--no-config','--load-scripts=no','--no-osc','--no-border','--title=SameeriVideoProbe','--no-sub','--msg-level=statusline=no','--osd-level=0','--ao=null','--vo=gpu','--gpu-api=opengl','--gpu-sw=yes','--hwdec=no','--geometry=336x192','--hidpi-window-scale=no','--script='+str(b.HERE/'video_probe.lua'),*cmd,'test.mkv'],folder,50,dict(os.environ,ERI_BENCH_SECONDS='1'))
    (folder/'log.txt').write_text(log)
    print(kind,log[-300:],flush=True)
    for key in ['video','window','result']:
        if not (folder/(key+'.png')).is_file(): continue
        out=b.ffmpeg(folder,'-i',key+'.png','-i','target.png','-filter_complex','[0:v]scale=336:192,format=yuv444p[a];[1:v]format=yuv444p[b];[a][b]ssim','-f','null','-')
        print(kind,key,out.split('All:')[-1][:8],flush=True)
cases={'plain':[],'sync':['--opengl-glfinish=yes'],'fbo':['--fbo-format=rgba16f','--opengl-glfinish=yes'],'swap':['--opengl-swapinterval=0','--opengl-glfinish=yes'],'noaudio':['--no-audio'],'next':['--vo=gpu-next'],'direct':['--vd-lavc-dr=no','--opengl-pbo=no'],'nofbo':['--gpu-dumb-mode=yes'],'nodither':['--dither-depth=no'],'gamma':['--target-trc=srgb','--target-prim=bt.709'],'nomerge':['--cscale=bilinear','--scale=bilinear'],'pbo':['--opengl-pbo=yes']}
for name,flags in cases.items():
    try: measure((name,flags))
    except Exception as e: print(name,str(e)[:400],flush=True)
