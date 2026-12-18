from pathlib import Path
import sys,re,logging
sys.path.insert(0,'inspection_lib')
import dnfile
from dncil.cil.body.reader import read_method_body_from_bytes
from dncil.clr.token import Token, StringToken
logging.disable(logging.WARNING)
pe=dnfile.dnPE('pc/Hongguo.Engine.dll')
def value(op):
 if isinstance(op,StringToken):
  s=pe.net.user_strings.get(op.rid)
  return str(s) if s else ''
 if isinstance(op,Token):
  obj=pe.net.mdtables.tables[op.table].get_with_row_index(op.rid)
  return str(getattr(obj,'Name',getattr(obj,'TypeName',op)))
 return str(op) if op is not None else ''
for typ in pe.net.mdtables.TypeDef:
 name=str(typ.TypeName)
 for ref in typ.MethodList:
  m=ref.row
  if not m.Rva:continue
  label=str(typ.TypeNamespace)+'.'+name+'::'+str(m.Name)
  if len(sys.argv)>1 and not re.search(sys.argv[1],label,re.I):continue
  try: ins=read_method_body_from_bytes(pe.get_data(m.Rva,32768)).instructions
  except Exception:continue
  if len(sys.argv)==1:
   paths=[value(i.operand) for i in ins if i.opcode.name=='ldstr' and re.search(r'/reading/|/novel/|/search/|video_model|\.fqnovel\.|/video_tab|/player/',value(i.operand),re.I)]
   if paths:print(hex(m.Rva),label,[s[:105] for s in paths if len(s)<250][:22])
  else:
   print('\n',hex(m.Rva),label)
   for i in ins:
    if i.opcode.name not in ('ldstr','call','callvirt','ldsfld','ldfld','stfld','newobj') and not i.opcode.name.startswith('ldc.i4'):continue
    val=value(i.operand)
    if len(val)>134 or re.search(r'^[a-zA-Z0-9+/=_-]{34,}$',val):continue
    print('%04d'%i.offset,i.opcode.name,val)
