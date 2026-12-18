from pathlib import Path
import sys,re,logging,json
sys.path.insert(0,str(Path(__file__).resolve().parent.parent/'inspection_lib'))
import dnfile
from dncil.cil.body.reader import read_method_body_from_bytes
from dncil.clr.token import Token, StringToken
logging.disable(logging.WARNING)
pe=dnfile.dnPE(sys.argv[1])
md=pe.net.mdtables
owners={id(m.row):t for t in md.TypeDef.rows for m in t.MethodList+t.FieldList}
def ident(obj):
 if obj is None:return '?'
 if hasattr(obj,'Method'):return ident(obj.Method.row)+'<'+obj.Instantiation.value.hex()+'>'
 if hasattr(obj,'Class'):return ident(obj.Class.row)+'::'+str(obj.Name)
 if hasattr(obj,'TypeName'):return str(obj.TypeNamespace)+'.'+str(obj.TypeName)
 if hasattr(obj,'Name'):return ident(owners.get(id(obj)))+'::'+str(obj.Name)
 if hasattr(obj,'Signature'):return 'TypeSpec('+obj.Signature.value.hex()+')'
 return repr(obj)
def value(op):
 if isinstance(op,StringToken):return repr(str(pe.net.user_strings.get(op.rid)))
 if isinstance(op,Token):
  try:return ident(md.tables[op.table].get_with_row_index(op.rid))
  except Exception:return str(op)
 return str(op) if op is not None else ''
pattern=sys.argv[2] if len(sys.argv)>2 else '.'
for typ in md.TypeDef.rows:
 for ref in typ.MethodList:
  m=ref.row
  label=ident(typ)+'::'+str(m.Name)
  if not re.search(pattern,label,re.I):continue
  print('\nMETHOD',hex(m.Rva),label,'SIG',m.Signature.value.hex(),[(x.row.Sequence,str(x.row.Name)) for x in m.ParamList])
  if not m.Rva:continue
  body=read_method_body_from_bytes(pe.get_data(m.Rva))
  for i in body.instructions:print(f'{i.offset:04x} {i.opcode.name:17s} {value(i.operand)}')
