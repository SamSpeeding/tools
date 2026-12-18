import urllib.request as u, urllib.error,urllib.parse as p,html,re,json,time,sys
base='http://127.0.0.1:18973/'
links=[html.unescape(x) for x in re.findall(r'href="(api.php\?[^"]+)"',u.urlopen(base,timeout=10).read().decode())]
rows=[]
seen=set()
for href in links:
    q=p.parse_qs(p.urlsplit(href).query)
    action=q['action'][0]
    if action in ['play','video','download']:continue
    if len(sys.argv)>1 and action not in sys.argv[1:]:continue
    row={'action':action,'href':href,'passed':False}
    try:
        with u.urlopen(base+href,timeout=38) as response:
            payload=json.load(response)
            d=payload['data']
            row['status']=response.status
            assert payload['code']==0
        if action in ('detail','episodes'):
            assert d['episodes'] and d['complete']
            row['episodes']=len(d['episodes'])
        elif action=='filters':
            assert d['rows']
            row['filters']=len(d['rows'])
        else:
            ids={i['series_id'] for i in d['items']}
            assert ids and len(ids)==len(d['items'])
            row['count']=len(ids)
            row['has_more']=d['has_more']
            if action=='search':row['source']=d.get('source')
            if d.get('source')=='suggest':assert not d['has_more'] and not d.get('next_url')
            if d['has_more'] and action not in seen:
                assert d['next_url'].startswith(base+'api.php?')
                time.sleep(0.6)
                with u.urlopen(d['next_url'],timeout=38) as response:
                    new_ids={i['series_id'] for i in json.load(response)['data']['items']}-ids
                assert new_ids
                seen.add(action)
                row['next_new']=len(new_ids)
        row['passed']=True
    except urllib.error.HTTPError as e:
        row['status']=e.code
        row['message']=json.load(e).get('error','')[:110]
    except Exception as e:
        row['error']=type(e).__name__
    rows.append(row)
    print(row,flush=True)
    time.sleep(.65)
print('Passed',sum(x['passed'] for x in rows),'of',len(rows))
if not all(x['passed'] for x in rows):sys.exit(1)
