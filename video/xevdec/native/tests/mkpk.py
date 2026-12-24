import json, subprocess, sys, os, struct, re
src, out = sys.argv[1], sys.argv[2]
j = json.loads(subprocess.check_output(['ffprobe','-v','error','-select_streams','v:0','-show_entries','packet=pts,pos,size:stream=codec_name,extradata','-show_data','-of','json',src]))
s = j['streams'][0]
ex = b''
for line in s.get('extradata','').split('\n'):
    m = re.match(r'^[0-9a-f]{8}: (.{39})', line)
    if m: ex += bytes.fromhex(m.group(1).replace(' ',''))
codec = {'h264':0,'hevc':1,'vp9':2,'av1':3}[s['codec_name']]
data = open(src,'rb').read()
with open(out,'wb') as f:
    f.write(struct.pack('<II', codec, len(ex)) + ex)
    for p in j['packets']:
        n, pos = int(p['size']), int(p['pos'])
        f.write(struct.pack('<Iq', n, p.get('pts', -(1<<63))) + data[pos:pos+n])
ff=os.environ.get('FFMPEG','ffmpeg')
dec = {2:[],3:['-c:v','libdav1d']}.get(codec,[])
fr = subprocess.check_output([ff,'-v','error','-threads','1']+dec+['-i',src,'-map','0:v:0','-copyts','-fps_mode','passthrough','-enc_time_base','demux','-f','framecrc','-']).decode()
open(out[:-3]+'.order','w').write(''.join(l.split(',')[2].strip()+'\n' for l in fr.split('\n') if l and l[0]!='#'))
