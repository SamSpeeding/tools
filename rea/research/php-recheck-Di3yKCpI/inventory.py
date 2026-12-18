from pathlib import Path
from zipfile import ZipFile
from hashlib import sha256
import re, struct, json, zlib
pkg=Path('HongguoWinUI-2.0.24-full.nupkg')
digest=sha256(pkg.read_bytes()).hexdigest()
assert digest=='238e51af0804c3b85a6e2a52d6d8f45d8204e82318bf076a4630e6ef2daa24d6',digest
out=Path('pc');out.mkdir(exist_ok=True)
record={'release':'https://github.com/M4St3r0/hongguo-downloader/releases/tag/v2.0.24','sha256':digest,'selected':{}}
def save(name,data):
 assert Path(name).name==name and '/' not in name and '\\' not in name
 (out/name).write_bytes(data)
 record['selected'][name]={'size':len(data),'sha256':sha256(data).hexdigest()}
with ZipFile(pkg) as z:
 record['entries']=len(z.namelist())
 print('members',len(z.namelist()),[x for x in z.namelist() if '/engine/' in x][:30])
 for name in ['HongguoWinUI.nuspec','lib/app/Hongguo.Engine.Client.dll','lib/app/engine/engine.json','lib/app/engine/hongguo-engine.exe','lib/app/engine/hongguo_core.dll']:
  save(Path(name).name,z.read(name))
b=(out/'hongguo-engine.exe').read_bytes()
sig=bytes.fromhex('8b1202b96a612038727b930214d7a03213f5b9e6efae3318ee3b2dce24b36aae')
pos=b.find(sig)
print('bundle signature',pos)
if pos>=8:
 start=struct.unpack_from('<q',b,pos-8)[0]
 print('bundle start',start)
 p=start
 def take(fmt):
  global p
  values=struct.unpack_from('<'+fmt,b,p)
  p+=struct.calcsize('<'+fmt)
  return values
 def string():
  global p
  n=0
  for i in range(5):
   cur=take('B')[0];n|=(cur&127)<<(i*7)
   if cur<128:break
  assert n<2048
  s=b[p:p+n].decode();p+=n;return s
 major,minor,cnt=take('IIi')
 print('bundle version/count',major,minor,cnt)
 assert 6<=major<30 and 0<cnt<=2000
 string()
 take('qqqqQ')
 files=[]
 for i in range(cnt):
  off,size,compressed,k=take('qqqB')
  name=string()
  files.append([name,size,k])
  if ('hongguo' in name.lower() or 'engine' in name.lower()) and name.endswith('.dll') and 'licens' not in name.lower():
   assert 0<size<=100000000 and off>=0
   data=zlib.decompress(b[off:off+compressed],-15) if compressed else b[off:off+size]
   assert len(data)==size
   save(name,data)
 print('engine members',[x for x in files if not x[0].startswith(('System','Microsoft'))][:34])
 record['bundle']=files
Path('pc-summary.json').write_text(json.dumps(record,indent=2))
print('analyzed',list(record['selected']))
