from collections import Counter
import io,json,pathlib,statistics,sys,subprocess
path=sys.argv[1]; area_width=int(sys.argv[2]); area_height=int(sys.argv[3]); start=float(sys.argv[4]); image_width=float(sys.argv[5]); fps=float(sys.argv[6]); hz=float(sys.argv[7]);
pts = json.loads(subprocess.check_output(['ffprobe','-v','error','-select_streams','v:0','-show_entries','frame=best_effort_timestamp_time','-of','json',path]))['frames']
raw=subprocess.Popen(['ffmpeg','-v','error','-i',path,'-vf','format=gray','-fps_mode','passthrough','-f','rawvideo','-'],stdout=subprocess.PIPE)
assert raw.stdout
size=area_width*area_height; changes=[]; prev=None
for frame in pts:
    data=raw.stdout.read(size)
    if len(data)!=size: break
    stripe=[int(start+(120+(bit+.5)*60)*image_width/960) for bit in range(12)]
    samples=[statistics.median(data[(area_height//2)*area_width+x-6:(area_height//2)*area_width+x+7]) for x in stripe]
    if not all(s<60 or s>188 for s in samples): continue
    id=sum(1<<bit for bit,s in enumerate(samples) if s>188)
    if id!=prev:
        changes.append((float(frame['best_effort_timestamp_time']),id)); prev=id
raw.wait()
if len(changes)<4:
    print(pathlib.Path(path).name,'too few coded frames:',len(changes));sys.exit(1)
transitions=list(zip(changes,changes[1:]))
intervals=[(b[0]-a[0])*1000 for a,b in transitions if 0<b[1]-a[1]<50]
ordered_ids=[b[1]-a[1] for a,b in transitions if 0<b[1]-a[1]<50]
skipped=sum(i-1 for i in ordered_ids); hist=Counter(round(v/8.333)*8.333 for v in intervals)
print(f'{pathlib.Path(path).stem}: {len(changes)} unique, first {changes[0][1]}, last {changes[-1][1]}, skipped {skipped}, backwards {sum(b[1]<a[1] for a,b in transitions)}, intervals >70 ms {sum(v>70 for v in intervals)}')
print(sorted((round(k,1),v) for k,v in hist.items()))
