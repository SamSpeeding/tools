"""Offline response health check, Python 3.9+. No network requests, authentication data, or URL output."""
import json, time, sys
from pathlib import Path
from collections import Counter

HERE = Path(__file__).resolve().parent
def default_files():
    return (sorted((HERE.parent/"latest-installer-20261026/private").glob("*.json")) +
            sorted((HERE.parent/"script-discovery-20261016/private").glob("*-single-control.json")))

def classify(payload):
    if not payload.strip():
        return "empty_http_body", []
    try:
        obj=json.loads(payload)
    except (ValueError, UnicodeError):
        return "invalid_json", []
    if isinstance(obj,dict):
        obj=obj.get("response",obj)
    if not isinstance(obj,dict):
        return "not_object", []
    if obj.get("error") or any(obj.get(k,0) not in (0,"0") for k in ("Code","code","status_code")):
        return "error_response", []
    data=obj.get("data")
    if not isinstance(data,dict):
        return "no_data", []
    if "video_model_data" in data:
        rows=data["video_model_data"]
        if not isinstance(rows,dict) or not rows:
            return "no_batch_entries", []
        return "batch", list(rows.items())
    if "video_model" in data:
        return "single", [(None,data)]
    return "no_recognized_model", []

def check(payloads,now):
    responses=Counter()
    models=Counter()
    outer={}
    single=set()
    for body in payloads:
        kind,rows=classify(body)
        responses[kind]+=1
        for episode,entry in rows:
            if not isinstance(entry,dict):
                models["malformed_entry"]+=1
                continue
            obj=entry.get("video_model")
            if isinstance(obj,str):
                try:obj=json.loads(obj)
                except ValueError:
                    models["malformed_model_json"]+=1
                    continue
            if not isinstance(obj,dict):
                models["missing_model"]+=1
                continue
            tracks=obj.get("video_list")
            if isinstance(tracks,dict):tracks=list(tracks.values())
            if not isinstance(tracks,list) or not tracks or not all(isinstance(t,dict) and t for t in tracks):
                models["malformed_or_empty_tracks"]+=1
                continue
            models["parsed_"+kind]+=1
            expiry=entry.get("expire_time")
            if not isinstance(expiry,(int,float)) or expiry<1_000_000_000 or expiry>10_000_000_000:
                models["unknown_expiry"]+=1
            elif expiry<=now:
                models["expired_"+kind]+=1
            else:models["future_expiry_"+kind]+=1
            key=obj.get("video_id")
            if not isinstance(key,str) or not key:
                models["no_inner_media_id"]+=1
            elif episode is not None:
                outer.setdefault(episode,set()).add(key)
                models["batch_id_different" if str(episode)!=key else "batch_id_equal"]+=1
            else:single.add(key)
    all_inner={k for v in outer.values() for k in v}
    return {"scope":"Offline structure and expiry only. No live model nor session test.",
        "response_counts":dict(responses),"model_counts":dict(models),"different_batch_episodes":len(outer),
        "batch_episodes_with_multiple_media_ids":sum(len(v)>1 for v in outer.values()),
        "single_media_ids_also_seen_in_batch":len(single & all_inner)}

def test():
    def data(d):return json.dumps({"data":d})
    row={"video_model":{"video_id":"test","video_list":[{"definition":"one"}]},"expire_time":1600000000}
    bodies=[" ","not json","null",'{"code":502}',"{}",data({}),data({"video_model_data":{}}),
            data({"video_model":"bad"}),data({"video_model":{"video_list":[]}}),data(row),
            data({"video_model_data":{"a":row,"b":None}})]
    result=check(bodies,1700000000)
    assert result["response_counts"]==dict(empty_http_body=1,invalid_json=1,not_object=1,error_response=1,
        no_data=1,no_recognized_model=1,no_batch_entries=1,single=3,batch=1)
    assert result["model_counts"]==dict(malformed_model_json=1,malformed_or_empty_tracks=1,
        parsed_single=1,expired_single=1,parsed_batch=1,expired_batch=1,batch_id_different=1,malformed_entry=1)
    assert result["single_media_ids_also_seen_in_batch"]==1
    print('PASS 11 synthetic response checks')

if __name__=="__main__":
    if sys.argv[1:]==["--test"]:
        test()
    else:
        inputs=[Path(p) for p in sys.argv[1:]] or default_files()
        if not inputs:sys.exit("No local response files")
        if any(not f.is_file() or f.stat().st_size>16*1024*1024 for f in inputs):
            sys.exit("Expected local response files up to 16 MiB each")
        print(json.dumps(check((f.read_bytes() for f in inputs),time.time()),indent=2))
