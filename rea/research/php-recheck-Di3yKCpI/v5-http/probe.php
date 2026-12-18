<?php
// This records sanitized HTTP metadata only. The application is not modified.
require __DIR__.'/observed_request.php';
require '/Users/tt/tools/rea/HongguoPHP/api.php';
$mode=$argv[1]??'baseline';
$GLOBALS['probe_case']=$mode;
try {
 if($mode==='detail'){
   $result=hg_api_dispatch(['action'=>'detail','series_id'=>'7689863296106646590'],'observed_app_request');
   $ok=count($result['episodes']??[])>0;
   $GLOBALS['probe_record']['episodes']=count($result['episodes']??[]);
 }else{
   $result=observed_app_request('POST','/novel/player/video_model/v1/',[],[
    'biz_param'=>['detail_page_version'=>0,'device_level'=>3,'disable_digg_stat'=>false,
      'disable_video_relate_book'=>false,'need_all_video_definition'=>true,'need_mp4_align'=>false,
      'use_os_player'=>false,'use_server_dns'=>false,'video_platform'=>1024],
    'video_id'=>'7689903116275174462']);
   $model=$result['data']['video_model']??null;
   if(is_string($model))$model=json_decode($model,true);
   $ok=is_array($model)&&!empty($model['video_list']);
 }
 $GLOBALS['probe_record']['pass']=$ok;
}catch(Throwable $e){
 $GLOBALS['probe_record']['pass']=false;
 $GLOBALS['probe_record']['error']=$e->getMessage();
}
$out=json_encode($GLOBALS['probe_record'],JSON_PRETTY_PRINT|JSON_UNESCAPED_UNICODE|JSON_UNESCAPED_SLASHES);
file_put_contents(__DIR__.'/'.$mode.'.json',$out."\n");
echo $out,"\n";
exit($GLOBALS['probe_record']['pass']?0:1);
