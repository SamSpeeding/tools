<?php
declare(strict_types=1);
require __DIR__.'/../../HongguoPHP/api.php';
function expect(bool $pass,string $description): void {
    if (!$pass) throw new RuntimeException($description);
    echo "PASS $description\n";
}
$sid='7683432711033211928';
$other='7698398270556474430';
$requests=[];
$suggest=['data'=>['query_result_v2'=>[
    ['name'=>'重生，他只做创一代','word_type_str'=>'title','keyword'=>$sid,
        'video_data'=>['series_id'=>$sid,'title'=>'他只做创一代','episode_cnt'=>73,'vid'=>'7689903116275174462']],
    ['name'=>'别名','word_type_str'=>'title','keyword'=>$sid],
    ['name'=>'无关热播剧','word_type_str'=>'title','keyword'=>'7666111222333444555'],
    ['name'=>'重生1977','word_type_str'=>'short_play_name','keyword'=>$other],
    ['name'=>'更多推荐','word_type_str'=>'common_query','keyword'=>'9999999999999999999'],
    ['name'=>'不可用','word_type_str'=>'title','keyword'=>'bad']
]]];
$stub=function($method,$path,$q)use(&$requests,$suggest){
    $requests[]=$path;
    if($path==='/reading/bookapi/search/tab/v')
        throw new RuntimeException('平台业务错误 101144：网络异常请稍后重试',101144);
    if($path==='/reading/bookapi/search/suggest/v' && $method==='GET' && $q['q']==='重生')return $suggest;
    throw new LogicException('unexpected request');
};
$p=['action'=>'search','q'=>'重生'];
$page=hg_api_dispatch($p,$stub);
expect(count($requests)===2&&array_column($page['items'],'series_id')===[$sid,$other],'distinct drama IDs, exclude keywords');
expect($page['items'][0]['episode_cnt']===73&&$page['items'][1]['title']==='重生1977','metadata and sparse suggestion');
expect($page['items'][0]['matched_title']==='重生，他只做创一代'&&$page['items'][0]['title']==='他只做创一代','show alias and canonical title separately');
expect(!hg_api_suggestions('找不到的剧名',fn()=>$suggest)['items'],'no unrelated recommendations when query misses');
expect(count(hg_api_suggestions('重 生 1977',fn()=>$suggest)['items'])===1,'ignore spacing and punctuation');
expect(str_contains($page['items'][1]['detail_url'],$other),'detail URL');
expect($page['source']==='suggest'&&!$page['has_more']&&!$page['next_url']&&!$page['next_cursor']&&$page['warnings'],'flag limited results without fake cursor');
$requests=[];
try{hg_api_dispatch($p+['cursor'=>'{"offset":10}'],$stub);throw new LogicException('page 2 repeated page 1');}
catch(RuntimeException $e){expect($e->getCode()===101144&&count($requests)===1,'never replay first page for a failed continuation');}
try{hg_api_dispatch($p,fn()=>throw new RuntimeException('upstream',401));throw new LogicException('unexpected success');}
catch(RuntimeException $e){expect($e->getCode()===401,'unrelated error not hidden');}
foreach ([''=> '空响应','not-json'=>'JSON','[]'=>'JSON'] as $s=>$key){
    try{hg_app_decode($s);throw new LogicException('accepted invalid response');}
    catch(RuntimeException $e){expect(str_contains($e->getMessage(),$key),'diagnostic for '.var_export($s,true));}
}
try{hg_app_decode('{"code":101144,"message":"网络异常请稍后重试"}');throw new LogicException('ignored business error');}
catch(RuntimeException $e){expect($e->getCode()===101144,'retain numeric business code');}
