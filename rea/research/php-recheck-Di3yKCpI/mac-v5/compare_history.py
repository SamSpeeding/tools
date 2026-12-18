"""Compare local test evidence. Do not output addresses, identifiers, headers or request bodies."""
import collections
import hashlib
import json
import re
from datetime import datetime
from pathlib import Path

HERE = Path(__file__).resolve().parent
LAB = HERE.parent
RESEARCH = LAB.parent
HTTP = LAB / "v5-http"

def read(name):
    return json.loads(name.read_bytes())

def main():
    probe = (HTTP/"probe.php").read_text()
    requested = re.search(r"'video_id'\s*=>\s*'(\d+)'",probe).group(1)
    series = re.search(r"'series_id'\s*=>\s*'(\d+)'",probe).group(1)
    source = RESEARCH.parent / read(HERE/"local-delivery.json")["source"]
    meta = read(source.with_suffix(".json"))
    post = [read(HTTP/(i+".json")) for i in ("baseline","http1","identity")]
    detail = read(HTTP/"detail.json")
    timestamp = datetime.fromisoformat(post[0]["now_utc"]).timestamp()
    assert meta["vid"] == requested and str(meta["series_id"]) == series and meta["index"] == 2
    assert hashlib.sha256(source.read_bytes()).hexdigest() == meta["sha256"] == read(HERE/"local-delivery.json")["sha256"]
    assert all(p["method"]=="POST" and p["status"]==200 and p["headers"]["content-length"]=="0" and
               p["raw_bytes"]==p["size_download"]==0 and not p["curl_errno_text"] for p in post)
    assert detail["pass"] and detail["raw_bytes"]>0
    assert all(p["path"]==post[0]["path"] for p in post)
    entries = collections.Counter()
    matches = collections.Counter()
    single = collections.Counter()
    sizes = collections.Counter()
    track_counts = collections.Counter()
    expired = 0
    for f in RESEARCH.rglob("*.json"):
        if f.is_symlink() or f.stat().st_size>16*1024*1024:
            continue
        raw = f.read_bytes()
        if b'"video_model"' not in raw and b'"video_model_data"' not in raw:
            continue
        try:
            obj = json.loads(raw)
        except ValueError:
            continue
        if not isinstance(obj,dict):
            continue
        response = obj.get("response",obj)
        data = response.get("data") if isinstance(response,dict) else None
        if not isinstance(data,dict):
            continue
        batch = data.get("video_model_data")
        if isinstance(batch,dict):
            group = f.relative_to(RESEARCH).parts[0]
            entries[group] += len(batch)
            if requested not in batch:
                continue
            matches[group] += 1
            row = batch[requested]
            expiry = row.get("expire_time")
            expired += int(isinstance(expiry,(int,float)) and 1e9 < expiry < timestamp)
            model = row["video_model"]
            if isinstance(model,str):
                model = json.loads(model)
            tracks = model["video_list"]
            track_counts[len(tracks)] += 1
            for track in tracks.values() if isinstance(tracks,dict) else tracks:
                info = track.get("video_meta",{})
                if info.get("definition")=="1080p":
                    sizes[info.get("size")] += 1
        elif data.get("video_model"):
            req = obj.get("request")
            body = req.get("body") if isinstance(req,dict) else None
            if isinstance(body,str):
                try:
                    body = json.loads(body)
                except ValueError:
                    body = None
            if not isinstance(body,dict) or not body.get("video_id"):
                single["unknown"] += 1
            elif str(body["video_id"])==requested:
                single["same_episode"] += 1
            else:
                single["other_episode"] += 1
    result = {
        "scope":"Offline JSON envelopes in the research directory, at most 16 MiB per file. Counts may include duplicate requests.",
        "post_runs_with_empty_upstream":len(post),
        "detail_episode_count":detail["episodes"],
        "sample_matches_test_episode_and_series":True,
        "sample_bytes":source.stat().st_size,
        "batch_entries_by_archive":dict(entries),
        "batch_entries_matching_episode":dict(matches),
        "matching_entries_expired_at_post_test":expired,
        "matching_entries_by_number_of_tracks":dict(track_counts),
        "matching_entries_by_1080p_declared_bytes":dict(sizes),
        "single_model_records_by_request_id":dict(single)
    }
    print(json.dumps(result,ensure_ascii=False,indent=2))
    (HERE/"history-comparison.json").write_text(json.dumps(result,ensure_ascii=False,indent=2)+"\n")

if __name__=="__main__":
    main()
