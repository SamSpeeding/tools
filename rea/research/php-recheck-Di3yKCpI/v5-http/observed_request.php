<?php
require '/Users/tt/tools/rea/HongguoPHP/common.php';
function observed_app_request(string $method,string $path,array $extraQuery=[],?array $payload=null): array {
    $allowed=[
        'GET'=>['/reading/bookapi/search/tab/v','/reading/bookapi/search/suggest/v','/reading/bookapi/bookmall/cell/change/v'],
        'POST'=>['/reading/distribution/category/landpage/v','/novel/player/multi_video_detail/v1/','/novel/player/video_model/v1/'],
    ];
    if(!in_array($path,$allowed[$method]??[],true)||($method==='GET'&&$payload!==null))throw new InvalidArgumentException('不支持的平台请求');
    foreach(['curl','zlib'] as $ext)if(!extension_loaded($ext))throw new RuntimeException("PHP 缺少扩展：$ext");
    [$query,$headers]=hg_profile();$query=array_merge($query,$extraQuery);
    $ts=time();$query['_rticket']=(string)(int)floor(microtime(true)*1000);
    $url='https://api5-normal-sinfonlinec.fqnovel.com'.$path.'?'.http_build_query($query,'','&',PHP_QUERY_RFC3986);
    $body=$payload===null?'':json_encode($payload,JSON_UNESCAPED_UNICODE|JSON_UNESCAPED_SLASHES|JSON_THROW_ON_ERROR);
    $headers['content-type']='application/json; charset=utf-8';
    if($payload!==null)$headers['x-ss-stub']=strtoupper(md5($body));
    $headers=array_merge($headers,hg_hm($url,$body,$ts),[
        'x-khronos'=>(string)$ts,'x-gorgon'=>hg_gorgon(parse_url($url,PHP_URL_QUERY),$body,$ts,random_int(0,65535)),
        'x-argus'=>base64_encode(pack('V',$ts)),'x-ladon'=>base64_encode(pack('N',$ts))]);
    $list=[];foreach($headers as $k=>$v)$list[]="$k: $v";
    $handle=curl_init($url);$raw='';$observedHeaders=[];
    $options=[CURLOPT_CUSTOMREQUEST=>$method,CURLOPT_HTTPHEADER=>$list,
        CURLOPT_HEADERFUNCTION=>static function($ch,string $line)use(&$observedHeaders):int{$observedHeaders[]=trim($line);return strlen($line);},
        CURLOPT_CONNECTTIMEOUT=>8,CURLOPT_TIMEOUT=>30,CURLOPT_FOLLOWLOCATION=>false,CURLOPT_PROTOCOLS=>CURLPROTO_HTTPS,
        CURLOPT_SSL_VERIFYPEER=>true,CURLOPT_SSL_VERIFYHOST=>2,CURLOPT_ENCODING=>'',
        CURLOPT_WRITEFUNCTION=>static function($ch,string $part)use(&$raw):int{if(strlen($raw)+strlen($part)>4*1024*1024)return 0;$raw.=$part;return strlen($part);}];
    if($payload!==null)$options[CURLOPT_POSTFIELDS]=$body;
    if(($GLOBALS['probe_case']??'')==='http1')$options[CURLOPT_HTTP_VERSION]=CURL_HTTP_VERSION_1_1;
    if(($GLOBALS['probe_case']??'')==='identity')$options[CURLOPT_ENCODING]='identity';
    curl_setopt_array($handle,$options);
    $ok=curl_exec($handle);$status=(int)curl_getinfo($handle,CURLINFO_RESPONSE_CODE);$error=curl_error($handle);$info=curl_getinfo($handle);curl_close($handle);
    $safe=[];$names=[];
    foreach($observedHeaders as $line){
        if(str_contains($line, ':')){[$key,$value]=explode(':',$line,2);$key=strtolower($key);$names[]=$key;
            if(in_array($key,['content-length','content-type','content-encoding','date','age','cache-control','server','x-cache','via']))$safe[$key]=trim($value);
        }
    }
    $meta=['case'=>$GLOBALS['probe_case'],'now_utc'=>gmdate('c'),'method'=>$method,'path'=>$path,
        'timestamp_delta_seconds'=>isset($safe['date'])?time()-strtotime($safe['date']):null,'status'=>$status,
        'headers'=>$safe,'header_names'=>$names,'raw_bytes'=>strlen($raw),'body_bytes'=>strlen($body),
        'http_version'=>$info['http_version']??null,'request_bytes'=>$info['request_size']??null,
        'size_download'=>$info['size_download']??null,'size_upload'=>$info['size_upload']??null,
        'redirect_count'=>$info['redirect_count']??null,
        'timings'=>array_intersect_key($info,array_flip(['namelookup_time','connect_time','appconnect_time','starttransfer_time','total_time'])),
        'curl_errno_text'=>$error,'response_body_sha256'=>hash('sha256',$raw)];
    $GLOBALS['probe_record']=$meta;
    if($ok===false)throw new RuntimeException('平台连接失败：'.$error);
    if($status!==200)throw new RuntimeException("平台 HTTP $status");
    return hg_app_decode($raw);
}
