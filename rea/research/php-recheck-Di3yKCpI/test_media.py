"""Isolated loopback integration test. Replaces the App response only in a temporary copy."""
import hashlib, json, os, re, shutil, socket, subprocess, tempfile, threading, time
from pathlib import Path
from http.server import BaseHTTPRequestHandler,ThreadingHTTPServer
from urllib.request import Request,build_opener,ProxyHandler
from urllib.error import HTTPError
app=Path(__file__).resolve().parents[2]/"HongguoPHP"
bundled=list(Path(__file__).resolve().parent.glob("media_tools/imageio_ffmpeg/binaries/ffmpeg-*"))
fixture_ffmpeg=os.environ.get('FIXTURE_FFMPEG',str(bundled[0]) if bundled else 'ffmpeg')
version=subprocess.check_output([fixture_ffmpeg,'-version'],text=True).splitlines()[0].split()[2]
print('Fixture muxer',version)
if version=='8.0':raise SystemExit('Use FIXTURE_FFMPEG with an alternate FFmpeg version. See REPORT.md about 8.0.')
client=build_opener(ProxyHandler({}))
vid='7689903116275174462'
class Source(BaseHTTPRequestHandler):
    def log_message(self,*args): pass
    def do_GET(self):
        assert self.path=='/sample.mp4'
        m=re.fullmatch(r'bytes=(\d+)-(\d+)',self.headers.get('Range',''))
        if not m:
            self.send_error(416)
            return
        start,end=map(int,m.groups())
        assert 0<=start<=end<size
        self.send_response(206)
        self.send_header('Content-Length',str(end-start+1))
        self.send_header('Content-Range',f'bytes {start}-{end}/{size}')
        self.end_headers()
        self.wfile.write(source[start:end+1])
def call(action,method='GET',ran=None):
    req=Request(base+'api.php?action='+action+'&vid='+vid,method=method,headers={'Range':ran} if ran else {})
    try:res=client.open(req,timeout=10)
    except HTTPError as err:res=err
    with res:return res.code,res.headers,res.read()
with tempfile.TemporaryDirectory() as tmp,ThreadingHTTPServer(('127.0.0.1',0),Source) as http:
    tmp=Path(tmp)
    subprocess.run(['ffmpeg','-v','error','-f','lavfi','-i','testsrc2=size=640x360:rate=25','-f','lavfi','-i',
                    'sine=frequency=440:sample_rate=44100','-t','4','-c:v','libx264','-preset','ultrafast',
                    '-c:a','aac','-movflags','+faststart',str(tmp/'source.mp4')],check=True)
    source=(tmp/'source.mp4').read_bytes()
    size=len(source)
    assert size>524288
    threading.Thread(target=http.serve_forever,daemon=True).start()
    root=tmp/'root'
    root.mkdir()
    for f in app.glob('*.php'):shutil.copy2(f,root/f.name)
    hub=root/'common.php'
    code=hub.read_text()
    signature='function hg_app_request('
    assert code.count(signature)==1
    stub="""function hg_app_request(string $method,string $path,array $query=[],?array $body=null):array {
        if($method!=='POST'||$path!=='/novel/player/video_model/v1/'||$body['video_id']!=='VID')throw new Exception('unexpected request');
        return hg_app_decode(file_get_contents(__DIR__.'/../response.json'));
    }
    """.replace('VID',vid)
    hub.write_text(code.replace(signature,stub+'function unused_request('))
    play=root/'play.php'
    body=play.read_text()
    assert body.count('$keys=[null];')==1
    play.write_text(body.replace('$keys=[null];',"$keys=[isset($track['test_key'])?hex2bin($track['test_key']):null];"))
    resp=tmp/'response.json'
    model={'video_list':{'one':{'main_url':f'http://127.0.0.1:{http.server_port}/sample.mp4',
                                   'video_meta':{'definition':'1080p','size':size}}}}
    def envelope(obj):return json.dumps({'code':0,'data':{'video_model':obj}})
    resp.write_text(envelope(json.dumps(model)))
    with socket.socket() as s:
        s.bind(('127.0.0.1',0))
        addr='127.0.0.1:'+str(s.getsockname()[1])
    base='http://'+addr+'/'
    php=subprocess.Popen(['php','-S',addr,'-t',str(root)],stderr=subprocess.DEVNULL,
                         env={**os.environ,'no_proxy':'127.0.0.1','NO_PROXY':'127.0.0.1'})
    try:
        for attempt in range(100):
            try:
                with client.open(base,timeout=1) as r:break
            except OSError:time.sleep(.03)
        status,h,b=call('video')
        assert status==200 and json.loads(b)['data']['video_model']==model,(status,b[:120])
        print('PASS video JSON string')
        # Replay historical model metadata through PHP. Never open old CDN links.
        old=sorted((app.parent/'research/script-discovery-20261016/private').glob('*-single-control.json'))
        assert len(old)==2
        for saved in old:
            original=json.loads(saved.read_text())['response']
            resp.write_text(json.dumps(original))
            status,h,b=call('video')
            parsed=json.loads(b)['data']['video_model']
            assert status==200 and parsed==json.loads(original['data']['video_model'])
            status,h,b=call('play','HEAD')
            assert status==200 and int(h['Content-Length'])>0 and not b
            print('PASS historical model JSON and play HEAD',saved.name,len(parsed['video_list']))
        resp.write_text(envelope(model))
        status,h,b=call('play','HEAD')
        assert status==200 and not b and int(h['Content-Length'])==size and h['Accept-Ranges']=='bytes'
        print('PASS object model / HEAD')
        for action,ran,start,end in [('play','bytes=0-255',0,255),('play','bytes=262099-263999',262099,263999),
                    ('play','bytes=-51',size-51,size-1),('download','bytes=11-120',11,120)]:
            status,h,b=call(action,ran=ran)
            assert status==206 and h['Content-Type']=='video/mp4' and b==source[start:end+1],(status,b[:120])
            assert h['Content-Range']==f'bytes {start}-{end}/{size}'
            assert h['Content-Disposition'].startswith('inline' if action=='play' else 'attachment')
            assert int(h['X-Upstream-Bytes-Before-Body'])<size
            print('PASS 206',action,ran)
        status,h,b=call('play',ran=f'bytes={size}-')
        assert status==416 and h['Content-Range']==f'bytes */{size}'
        print('PASS unsatisfiable range 416')
        status,h,b=call('download')
        assert status==200 and h['Content-Disposition'].startswith('attachment') and b==source
        (tmp/'download.mp4').write_bytes(b)
        subprocess.run(['ffmpeg','-v','error','-xerror','-i',str(tmp/'download.mp4'),'-map','0:v','-map','0:a','-f','null','-'],check=True)
        print('PASS full download / byte equality / audio & video decode',len(b),hashlib.sha256(b).hexdigest())
        # Use only locally generated content. Inject a test key directly at the
        # media reader boundary in the isolated copy, independent of App secrets.
        key='0123456789abcdef' * 2
        subprocess.run([fixture_ffmpeg,'-v','error','-i',str(tmp/'source.mp4'),'-c','copy','-movflags','+faststart',
                        '-encryption_scheme','cenc-aes-ctr','-encryption_key',key,
                        '-encryption_kid','fedcba9876543210'*2,str(tmp/'cenc.mp4')],check=True)
        source=(tmp/'cenc.mp4').read_bytes()
        size=len(source)
        assert b'encv' in source and b'enca' in source
        model['video_list']['one']['video_meta']['size']=size
        model['video_list']['one']['test_key']=key
        resp.write_text(envelope(model))
        status,h,clear=call('download')
        assert status==200 and len(clear)==size and clear!=source,(status,clear[:130])
        (tmp/'clear.mp4').write_bytes(clear)
        def frames(name,opts=(),decoder='ffmpeg'):
            return subprocess.check_output([decoder,'-v','error','-xerror',*opts,'-i',str(tmp/name),
                            '-map','0:v','-map','0:a','-f','streamhash','-hash','sha256','-'])
        assert frames('cenc.mp4',['-decryption_key',key],fixture_ffmpeg)==frames('source.mp4',decoder=fixture_ffmpeg)
        print('PASS encrypted fixture verification using FFmpeg')
        ref=(tmp/'source.mp4').read_bytes()
        def payload(data):return data[data.index(b'mdat')+4:]
        x,y=payload(ref),payload(clear)
        assert x==y
        print('PASS media payload matches original',len(x))
        hashes=frames('clear.mp4')
        assert hashes==frames('source.mp4') and len(hashes.splitlines())==2
        print('PASS locally encrypted sample / decoded audio & video hashes match')
        for start,end in [(0,255),(262123,263888),(size-106,size-1)]:
            status,h,b=call('play',ran=f'bytes={start}-{end}')
            assert status==206 and b==clear[start:end+1],(status,len(b))
        print('PASS encrypted sample / three Range reads match decrypted file')
        for raw,expect in [('', '平台返回空响应'), (envelope(''),'视频模型为空'),(envelope('invalid'),'视频模型 JSON'),
                    (envelope({'video_list':'broken'}),'视频列表')]:
            resp.write_text(raw)
            for action in ['video','play','download']:
                status,h,b=call(action)
                err=json.loads(b).get('error','')
                assert status==502 and expect in err and 'Syntax error' not in err and 'Content-Disposition' not in h,(action,status,err)
            print('PASS 502',expect,'on all three actions')
    finally:
        php.terminate()
        php.wait(timeout=5)
        http.shutdown()
