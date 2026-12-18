"""Compare network/domain and licensing markers, collecting summaries only. No PC code is executed."""
from version_inventory import directory, readmember,base,concurrent,io,sys,hashlib,json,zipfile,Path,re,collections
sys.path.insert(0,'inspection_lib')
import pefile,dnfile,logging
logging.disable(logging.WARNING)

def markers(payload):
    slices=[payload, payload[::2],payload[1::2]]
    categories={
     "author_domain":b"hongguodownloader.com","catalog_domain":b"fqnovel.com","platform_security_domain":b"zijieapi.com",
     "user_access":b"licens","quota":b"quota","free_limit":b"free_limit","activation":b"activat",
     "download_check":b"download_check","download_check_hyphen":b"download-check",
     "subscription":b"subscription","device_session":b"sditoken","v5":b"metasec","model":b"video_model"}
    return sorted(k for k,v in categories.items() if any(v in part.lower() for part in slices))
def describe(tag):
    info=directory(tag)
    files=info[1]
    chosen=[f for f in files if Path(f).name in {'engine.jar','helper.jar','Hongguo.Licensing.dll','hongguo_core.dll'}]
    out={'tag':tag,'source':'Local archive' if tag=='v2.0.24' else 'GitHub release ZIP selected members only, CRC32 checked','parts':{}}
    for file in chosen:
        if tag=='v2.0.24':
            with zipfile.ZipFile('HongguoWinUI-2.0.24-full.nupkg') as z:payload=z.read(file)
        else:payload=readmember(info,file)
        part=dict(size=len(payload),sha256=hashlib.sha256(payload).hexdigest())
        if file.endswith('.jar'):
            with zipfile.ZipFile(io.BytesIO(payload)) as j:
                items=[i for i in j.infolist() if i.filename.endswith('.class')]
                assert sum(m.file_size for m in items)<20000000
                sets=[markers(j.read(m)) for m in items]
                part['class_count']=len(items)
                part['occurrences_by_class']=dict(collections.Counter(x for names in sets for x in names))
                part['mixed_vendor_and_model']=sum('author_domain' in keys and 'model' in keys for keys in sets)
        elif file.endswith('Licensing.dll'):
            part['markers']=markers(payload)
            pe=dnfile.dnPE(data=payload)
            md=pe.net.mdtables
            asm=[str(x.Name) for x in md.AssemblyRef.rows]
            part['references_http_assembly']=any(x.startswith('System.Net.Http') for x in asm)
            part['related_application_assemblies']=[x for x in asm if 'hongguo' in x.lower()]
            symbol_names=[str(x.Name) for t in (md.MethodDef.rows,md.MemberRef.rows) for x in t]
            part['method_categories']={k:sum(bool(re.search(expr,x,re.I)) for x in symbol_names) for k,expr in {'quota_or_usage':'quota|usage|limit|allowance','authorization':'activate|licens|entitlement|subscription|purchase','platform_security':'sditoken|metasec|playbackv5|tabv5','video_models':'videomodel|video_model'}.items()}
        else:
            pe=pefile.PE(data=payload)
            part['markers']=markers(payload)
            symbols=[s.name or b'' for s in pe.DIRECTORY_ENTRY_EXPORT.symbols]
            part['export_categories']={k:sum(bool(re.search(expr,x,re.I)) for x in symbols) for k,expr in {'v5':b'v5','sdi':b'sdi','licensing':b'licen|activat|entitlement|purchase'}.items()}
            part['windows_network_library_import']=any(re.search(rb'winhttp|wininet|ws2_32|urlmon',s.dll,re.I) for s in pe.DIRECTORY_ENTRY_IMPORT)
        out['parts'][Path(file).name]=part
    (base/(tag+'.architecture.json')).write_text(json.dumps(out,indent=2)+'\n')
    print(tag, 'ok',sorted(out['parts']),flush=True)
if __name__=='__main__':
    tags=sys.argv[1:]
    with concurrent.futures.ThreadPoolExecutor(3) as ex:
        jobs={ex.submit(describe,tag):tag for tag in tags}
        for job in concurrent.futures.as_completed(jobs):
            if job.exception():print(jobs[job],'error',str(job.exception())[:160])
