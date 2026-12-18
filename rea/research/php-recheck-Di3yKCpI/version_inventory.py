"""Read release metadata and compare public package inventories. No execution of PC binaries."""
import io,sys,hashlib,json,struct,zlib,subprocess,zipfile,re,collections,concurrent.futures
from pathlib import Path
repo='https://github.com/M4St3r0/hongguo-downloader/releases/download/'
releases={v['tag']:v for v in json.loads(Path('release-history.json').read_text())}
base=Path('versions')
base.mkdir(exist_ok=True)
def getrange(a,start,end):
    url=a['browser_download_url']
    assert url.startswith(repo) and 0<=start<end<=a['size']
    count=end-start
    r=subprocess.run(['curl','--disable','-fLsS','--proto','=https','--proto-redir','=https','--retry','1','--connect-timeout','10','--max-time','100','--max-filesize',str(count),'--range',f'{start}-{end-1}',url],capture_output=True)
    if r.returncode or len(r.stdout)!=count:
        raise RuntimeError((a['name'],start,count,r.returncode,len(r.stdout)))
    return r.stdout
def directory(tag):
    a=next(a for a in releases[tag]['assets'] if a['name'].endswith('-full.nupkg'))
    f=base/(tag+'.dir')
    size=a['size']
    data=f.read_bytes() if f.exists() else getrange(a,size-65536,size)
    end=data.rfind(b'PK\x05\x06')
    assert end>=0
    length,offset=struct.unpack_from('<II',data,end+12)
    assert 0<length<4*1024*1024 and length+offset<=size
    if offset<size-len(data):data=getrange(a,offset,size-len(data))+data
    if not f.exists():f.write_bytes(data)
    idx=zipfile.ZipFile(io.BytesIO(data))
    entries={i.filename:(size-len(data)+i.header_offset,i) for i in idx.infolist()}
    return a,entries
def readmember(info,filename):
    a,index=info
    start,member=index[filename]
    assert 0<member.file_size<=130000000 and member.compress_size<80000000
    end=min([s for s,i in index.values() if s>start]+[a['size']])
    assert 0<end-start<85000000
    body=getrange(a,start,end)
    assert body[:4]==b'PK\x03\x04'
    skip=30+sum(struct.unpack_from('<HH',body,26))
    assert body[30:30+len(filename)]==filename.encode()
    payload=body[skip:skip+member.compress_size]
    if member.compress_type==8:
        inflater=zlib.decompressobj(-15)
        payload=inflater.decompress(payload,member.file_size+1)
        assert inflater.eof
    else:assert member.compress_type==0
    assert len(payload)==member.file_size and zlib.crc32(payload)==member.CRC
    return payload
def inspect(tag):
    a,index=directory(tag)
    out={'release':releases[tag]['page'],'archive':a['name'],'total':len(index),'selected':{}}
    for f,(_,i) in index.items():
        if '/engine/' in f.lower() or 'hongguo.licensing.dll' in f.lower() or 'hongguo.engine.dll' in f.lower():
            out['selected'][f]=[i.file_size,i.compress_size,format(i.CRC,'08x')]
    (base/(tag+'.json')).write_text(json.dumps(out,indent=2))
    print(tag,len(index),[(f.split('/')[-1],s[1]//1000,s[2]) for f,s in out['selected'].items() if not re.search('runtime|ffmpeg|json|\\.pdb',f,re.I)][:14],flush=True)
if __name__=='__main__':
    tags=[t for t in releases if t.startswith('v2.')]
    with concurrent.futures.ThreadPoolExecutor(3) as ex:
        results={ex.submit(inspect,t):t for t in tags}
        for f in concurrent.futures.as_completed(results):
            if f.exception():print('Inventory unavailable',results[f],type(f.exception()).__name__,str(f.exception())[:120])
