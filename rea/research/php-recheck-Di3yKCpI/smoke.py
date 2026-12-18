import urllib.request as u,urllib.error,urllib.parse as p,html,re,json,sys
base='http://127.0.0.1:18973/'
links=[html.unescape(x) for x in re.findall(r'href="(api.php\?[^"]+)"',u.urlopen(base,timeout=10).read().decode())]
actions={}
for href in links:actions.setdefault(p.parse_qs(p.urlparse(href).query)['action'][0],href)
bad=[]
for a in (sys.argv[1:] or ['video','play','download','search','rank','filters','category','latest','detail','episodes']):
 try:
  stream=a in ('play','download')
  req=u.Request(base+actions[a],headers={'Range':'bytes=0-255'} if stream else {})
  try:r=u.urlopen(req,timeout=24)
  except urllib.error.HTTPError as e:r=e
  body=r.read(10485760); r.close()
  if 'json' in r.headers.get('Content-Type',''):
   j=json.loads(body); d=j.get('data') or {}
   info=[j.get(k) for k in ['code','Code','message','error'] if k in j]
   n={k:len(x) for k,x in d.items() if isinstance(x,(list,dict))} if isinstance(d,dict) else len(d)
   ok=not stream and r.code==200 and j.get('code')==0 and bool(d)
   if a=='video':
    m=d.get('video_model') or {}; n=len(m.get('video_list') or []) if isinstance(m,dict) else None
    ok=ok and bool(n)
   print(a,r.code,str(info)[:180],str(n)[:150],ok,flush=True)
  else:
   ok=stream and r.code==206 and len(body)==256 and body[4:8]==b'ftyp'
   print(a,r.code,r.headers.get("Content-Type"),r.headers.get('Content-Range'),len(body),ok,flush=True)
  if not ok:bad.append(a)
 except Exception as ex: print(a,type(ex).__name__,str(ex)[:90],flush=True);bad.append(a)
if bad:sys.exit('FAIL '+','.join(bad))