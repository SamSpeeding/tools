"""Offline I/O inventory for the local v2.0.24 core. Output aggregate observations only."""
from pathlib import Path
import sys, re, hashlib, json, collections
sys.path.insert(0, "inspection_lib")
import capstone as cs, pefile
from capstone.x86_const import X86_REG_RIP, X86_OP_IMM, X86_OP_MEM
path=Path("pc/hongguo_core.dll")
b=path.read_bytes()
sha=hashlib.sha256(b).hexdigest()
assert sha=="94dc0968302baffd49e2cad89ff11c05c11d459bf4c0366e4d36a10d1c0a13a4"
pe=pefile.PE(data=b)
base=pe.OPTIONAL_HEADER.ImageBase
section=next(s for s in pe.sections if s.Name.startswith(b'.text'))
code=section.get_data()
start=base+section.VirtualAddress
end=start+section.Misc_VirtualSize
iat={i.address:(l.dll.decode(),i.name.decode() if i.name else '#ordinal')
    for k in ('DIRECTORY_ENTRY_IMPORT','DIRECTORY_ENTRY_DELAY_IMPORT')
    for l in getattr(pe,k,[]) for i in l.imports}
groups=collections.defaultdict(list)
for e in pe.DIRECTORY_ENTRY_EXPORT.symbols:
    n=(e.name or b'').lower()
    group=('V5 signer' if b'sign' in n and b'v5' in n else 'V5 setup and status' if b'v5' in n
        else 'session outbound builder' if b'sdi' in n and b'build' in n else 'session reply parser' if b'sdi' in n else 'other')
    groups[group].append(base+e.address)
urlpos=base+pe.get_rva_from_offset(b.index(b'https://mssdk.zijieapi.com'))
md=cs.Cs(cs.CS_ARCH_X86, cs.CS_MODE_64)
md.detail=True
blocks={}
def block(addr):
    if addr in blocks:return blocks[addr]
    links=set()
    flags=collections.Counter()
    imports=set()
    limit=min(2048,end-addr)
    last=addr
    for ins in md.disasm(code[addr-start:addr-start+limit],addr):
        last=ins.address+ins.size
        slot=None
        ops=ins.operands
        for op in ops:
            if op.type==X86_OP_MEM and op.mem.base==X86_REG_RIP:
                ea=last+op.mem.disp
                if ea in iat:imports.add(iat[ea][1]);slot=ea
                if urlpos<=ea<urlpos+26:flags['sdk_host_refs']+=1
        if ins.group(cs.CS_GRP_CALL) or ins.group(cs.CS_GRP_JUMP):
            if ops and ops[0].type==X86_OP_IMM:
                t=ops[0].imm
                if start<=t<end:links.add(t)
                else:flags['outside_code']+=1
            elif slot is None:flags['indirect_sites']+=1
            if ins.group(cs.CS_GRP_JUMP):
                if ins.mnemonic!='jmp' and last<end:links.add(last)
                break
        if ins.group(cs.CS_GRP_RET) or ins.mnemonic in ('int3','ud2','hlt'):break
    else:
        if last-addr>limit-16 and last<end:links.add(last)
        else:flags['decode_gaps']+=1
    blocks[addr]=links,flags,imports
    return blocks[addr]
def assess(roots):
    todo=list(roots)
    seen=set()
    details=collections.Counter()
    imports=set()
    while todo:
        addr=todo.pop()
        if addr in seen:continue
        seen.add(addr)
        links,flags,calls=block(addr)
        todo.extend(links-seen)
        details.update(flags)
        imports|=calls
    return dict(entries=len(roots),sdk_literal_seen=bool(details['sdk_host_refs']),unresolved_indirect_instructions=details['indirect_sites'],decode_gaps=details['decode_gaps'],out_of_section=details['outside_code'],imported_api_count=len(imports),
        file_io=sorted(n for n in imports if re.search('ReadFile|WriteFile|CreateFile|MoveFile|DeleteFile',n)),
        dynamic_loading=sorted(n for n in imports if re.search('GetProcAddress|LoadLibrary',n)),
        windows_media=sorted(n for n in imports if n.startswith("MF") or n=="CoCreateInstance"),
        classic_network=sorted(n for n in imports if re.search('^(WinHttp|Internet|WSA|connect|socket|bind|send|recv|UrlDownload|HttpOpen|DnsQuery|getaddrinfo)',n,re.I)))
result=dict(sha256=sha,tool='capstone '+cs.__version__,import_slots=len(iat),dlls=sorted(set(d.lower() for d,_ in iat.values())),
            delayed_imports=len(getattr(pe,'DIRECTORY_ENTRY_DELAY_IMPORT',[])),
            groups={g:assess(roots) for g,roots in sorted(groups.items())},
            limitations='Follows direct branches and calls. Counts refer to decoded instructions in basic block walks, including shared tails. Indirect calls, dynamic imports, code and data reachable only by pointers and load-time side effects are not ruled out. No execution.')
print(json.dumps(result,indent=2))
