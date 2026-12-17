# E盘整理脚本 - 项目/媒体/文档/待清理 分类移动
# 原则：软件安装类一律不动（Program Files/SteamLibrary/ollama/IDE/运行时/DuckEXE/_internal/douyin/program 等）
# 跳过被占用文件，记录日志

$ErrorActionPreference = 'Continue'
$logPath = 'D:\Code\Sadock\E盘整理日志.txt'
"===== E盘整理日志 $(Get-Date) =====" | Out-File $logPath -Encoding utf8

# 映射表: s=源 d=目标
$moves = @(
  # ---- 01_项目 ----
  @{s='E:\ERCProject';              d='E:\01_项目\ERC毕业设计\ERCProject'},
  @{s='E:\ERCforVue';               d='E:\01_项目\ERC毕业设计\ERCforVue'},
  @{s='E:\ERCforteacher';           d='E:\01_项目\ERC毕业设计\ERCforteacher'},
  @{s='E:\ERC_LLM';                 d='E:\01_项目\ERC毕业设计\ERC_LLM空目录'},
  @{s='E:\DeepSeek-R1';             d='E:\01_项目\ERC毕业设计\DeepSeek-R1论文资料'},
  @{s='E:\feiyi_Vue';               d='E:\01_项目\feiyi非遗平台\feiyi_Vue'},
  @{s='E:\feiyiProject';            d='E:\01_项目\feiyi非遗平台\feiyiProject'},
  @{s='E:\feiyue';                  d='E:\01_项目\feiyi非遗平台\feiyue旧版'},
  @{s='E:\Code\fangQingSong';       d='E:\01_项目\fangQingSong放轻松\fangQingSong完整版'},
  @{s='E:\Code\fangqingsongAdmin';  d='E:\01_项目\fangQingSong放轻松\fangqingsongAdmin管理后台'},
  @{s='E:\fangQingSong';            d='E:\01_项目\fangQingSong放轻松\fangQingSong旧版'},
  @{s='E:\心理备份';                d='E:\01_项目\fangQingSong放轻松\心理备份'},
  @{s='E:\emotion_backend';         d='E:\01_项目\fangQingSong放轻松\emotion_backend'},
  @{s='E:\Code\xiaoYagemini';       d='E:\01_项目\Emotion小黄鸭\xiaoYagemini'},
  @{s='E:\Code\sDuckEmotion';       d='E:\01_项目\Emotion小黄鸭\sDuckEmotion'},
  @{s='E:\Code\FaceToEmotion';      d='E:\01_项目\Emotion小黄鸭\FaceToEmotion'},
  @{s='E:\Code\faceLVmodel';        d='E:\01_项目\Emotion小黄鸭\faceLVmodel'},
  @{s='E:\Code\Faceemotion';        d='E:\01_项目\Emotion小黄鸭\Faceemotion'},
  @{s='E:\Code\hh';                 d='E:\01_项目\Emotion小黄鸭\hh'},
  @{s='E:\Code\emotion-master';     d='E:\01_项目\Emotion小黄鸭\emotion-master研究'},
  @{s='E:\Code\face_emotion_recognition-master'; d='E:\01_项目\Emotion小黄鸭\face_emotion_recognition研究'},
  @{s='E:\Code\emotion_Graph_RAG';  d='E:\01_项目\Emotion小黄鸭\emotion_Graph_RAG'},
  @{s='E:\emotionPython';           d='E:\01_项目\Emotion小黄鸭\emotionPython'},
  @{s='E:\emotionProject';          d='E:\01_项目\Emotion小黄鸭\emotionProject'},
  @{s='E:\meteorological_big-data'; d='E:\01_项目\气象万千\meteorological_big-data'},
  @{s='E:\meteorological_big-data_-vue'; d='E:\01_项目\气象万千\meteorological_big-data_-vue重复副本'},
  @{s='E:\Meteorological_bigData_Vue'; d='E:\01_项目\气象万千\Meteorological_bigData_Vue'},
  @{s='E:\qixiangwanqian_vue';      d='E:\01_项目\气象万千\qixiangwanqian_vue'},
  @{s='E:\meteorological_big-data_vue'; d='E:\01_项目\气象万千\meteorological_big-data_vue后端'},
  @{s='E:\data_Handle';             d='E:\01_项目\气象万千\data_Handle数据处理'},
  @{s='E:\chinaEchart';             d='E:\01_项目\气象万千\chinaEchart'},
  @{s='E:\InterfaceText210';        d='E:\01_项目\课程实验\InterfaceText系列\InterfaceText210'},
  @{s='E:\InterfaceText255';        d='E:\01_项目\课程实验\InterfaceText系列\InterfaceText255'},
  @{s='E:\InterfaceText232';        d='E:\01_项目\课程实验\InterfaceText系列\InterfaceText232'},
  @{s='E:\InterfaceText210_1';      d='E:\01_项目\课程实验\InterfaceText系列\InterfaceText210_1空'},
  @{s='E:\InterfaceProgram';        d='E:\01_项目\课程实验\InterfaceText系列\InterfaceProgram空'},
  @{s='E:\SpringBootdemo_210';      d='E:\01_项目\课程实验\SpringBootDemo系列\SpringBootdemo_210'},
  @{s='E:\SpringBootdemo_232';      d='E:\01_项目\课程实验\SpringBootDemo系列\SpringBootdemo_232'},
  @{s='E:\SpringBootdemo_255';      d='E:\01_项目\课程实验\SpringBootDemo系列\SpringBootdemo_255'},
  @{s='E:\SpringBootDemo-255';      d='E:\01_项目\课程实验\SpringBootDemo系列\SpringBootDemo-255'},
  @{s='E:\springboot-demo-210';     d='E:\01_项目\课程实验\SpringBootDemo系列\springboot-demo-210'},
  @{s='E:\SpringBootDemo-210';      d='E:\01_项目\课程实验\SpringBootDemo系列\SpringBootDemo-210空'},
  @{s='E:\eureka';                  d='E:\01_项目\课程实验\eureka'},
  @{s='E:\JavaEE';                  d='E:\01_项目\JavaEE课设\JavaEE'},
  @{s='E:\productory';              d='E:\01_项目\JavaEE课设\productory黑神话课设'},
  @{s='E:\MOLI';                    d='E:\01_项目\MOLI情侣应用\MOLI'},
  @{s='E:\moliDate';                d='E:\01_项目\MOLI情侣应用\moliDate小程序'},
  @{s='E:\GogleNet';                d='E:\01_项目\GogleNet电商'},
  @{s='E:\Qclaw';                   d='E:\01_项目\QclawAI网关'},
  @{s='E:\SHJ';                     d='E:\01_项目\SHJ山海经'},
  @{s='E:\dm001';                   d='E:\01_项目\dm001医疗图谱问答'},
  @{s='E:\sanjiang';                d='E:\01_项目\sanjiang三江'},
  @{s='E:\tian_pro';                d='E:\01_项目\tian_pro'},
  @{s='E:\env_protect';             d='E:\01_项目\env_protect环保平台'},
  @{s='E:\TextVue';                 d='E:\01_项目\TextVue'},
  @{s='E:\textOllama';              d='E:\01_项目\textOllama'},
  @{s='E:\VueStudy';                d='E:\01_项目\VueStudy'},
  @{s='E:\zyxPython';               d='E:\01_项目\zyx系列\zyxPython'},
  @{s='E:\zyxSpringBoot';           d='E:\01_项目\zyx系列\zyxSpringBoot'},
  @{s='E:\ZyxVue';                  d='E:\01_项目\zyx系列\ZyxVue'},
  @{s='E:\graphApps';               d='E:\01_项目\graphApps'},
  @{s='E:\AIservice';               d='E:\01_项目\AIservice'},
  @{s='E:\AlipayCloudBlank';        d='E:\01_项目\AlipayCloudBlank'},
  @{s='E:\jiaowuchuText';           d='E:\01_项目\jiaowuchuText爬虫'},
  @{s='E:\flu';                     d='E:\01_项目\flu静态网站'},
  @{s='E:\qiangpiao';               d='E:\01_项目\qiangpiao抢票脚本'},
  @{s='E:\SQLConvertER-master';     d='E:\01_项目\SQLConvertER工具'},
  @{s='E:\motionCapture.js-master'; d='E:\01_项目\motionCapture插件'},
  @{s='E:\Prediction-main';         d='E:\01_项目\Prediction研究'},
  @{s='E:\SCB-dataset-main';        d='E:\01_项目\SCB行为检测研究'},
  @{s='E:\Big-Data-Demo-master';    d='E:\01_项目\Big-Data-Demo'},
  @{s='E:\BERT-DES-master';         d='E:\01_项目\NLP研究\BERT-DES'},
  @{s='E:\sentiment-analysis-master'; d='E:\01_项目\NLP研究\sentiment-analysis'},
  @{s='E:\Luoke';                   d='E:\01_项目\Luoke沉船纪录片素材'},
  @{s='E:\Code\AiforHTy-main';      d='E:\01_项目\Code项目\AiforHTy航天问答'},
  @{s='E:\Code\JSFY-main';          d='E:\01_项目\Code项目\JSFY非遗小程序'},
  @{s='E:\Code\Path-Planning';      d='E:\01_项目\Code项目\Path-Planning路径规划'},
  @{s='E:\Code\qzone-history-main'; d='E:\01_项目\Code项目\qzone-history'},
  @{s='E:\Code\repair';             d='E:\01_项目\Code项目\repair维修系统'},
  @{s='E:\Code\backend';            d='E:\01_项目\Code项目\backend'},
  @{s='E:\Code\PythonProject';      d='E:\01_项目\Code项目\PythonProject'},
  @{s='E:\Code\oneTwo';             d='E:\01_项目\Code项目\oneTwo'},
  @{s='E:\Code\yier';               d='E:\01_项目\Code项目\yier'},
  # ---- 02_媒体 ----
  @{s='E:\Videos';                  d='E:\02_媒体\Videos'},
  @{s='E:\video';                   d='E:\02_媒体\video'},
  @{s='E:\Images';                  d='E:\02_媒体\Images'},
  @{s='E:\img';                     d='E:\02_媒体\img'},
  @{s='E:\Music';                   d='E:\02_媒体\Music'},
  @{s='E:\clips';                   d='E:\02_媒体\clips'},
  @{s='E:\captures';                d='E:\02_媒体\captures'},
  # ---- 03_文档 ----
  @{s='E:\Documents';               d='E:\03_文档\Documents'},
  @{s='E:\Archives';                d='E:\03_文档\Archives'},
  # ---- 04_安装包下载 ----
  @{s='E:\Installers';              d='E:\04_安装下载\Installers'},
  @{s='E:\Office2016';              d='E:\04_安装下载\Office2016'},
  @{s='E:\PS安装包';                d='E:\04_安装下载\PS安装包'},
  @{s='E:\Python 3.11(2).2';        d='E:\04_安装下载\Python3.11安装包'},
  @{s='E:\Navicat Premium v17.0.4 x64'; d='E:\04_安装下载\Navicat17安装包'},
  @{s='E:\BaiduNetdiskDownload';    d='E:\04_安装下载\BaiduNetdiskDownload网盘下载'},
  # ---- 05_待清理 ----
  @{s='E:\ERC_Ubuntu';              d='E:\05_待清理\ERC_Ubuntu虚拟机镜像'},
  @{s='E:\dist';                    d='E:\05_待清理\dist构建产物'},
  @{s='E:\distributions';           d='E:\05_待清理\distributionsPython包'},
  @{s='E:\nodejs245osnvj';          d='E:\05_待清理\nodejs245osnvj临时'},
  @{s='E:\venv';                    d='E:\05_待清理\venv虚拟环境'},
  @{s='E:\tmp';                     d='E:\05_待清理\tmp'},
  @{s='E:\timelines';               d='E:\05_待清理\timelines'},
  @{s='E:\release-notes-cache';     d='E:\05_待清理\release-notes-cache'},
  @{s='E:\.net';                    d='E:\05_待清理\空目录\.net'},
  @{s='E:\.NETPackae';              d='E:\05_待清理\空目录\.NETPackae'},
  @{s='E:\updates';                 d='E:\05_待清理\空目录\updates'},
  @{s='E:\wx_uniapp';               d='E:\05_待清理\空目录\wx_uniapp'},
  @{s='E:\WEB';                     d='E:\05_待清理\旧残留\WEB'},
  @{s='E:\projects';                d='E:\05_待清理\旧残留\projects'},
  @{s='E:\mnt';                     d='E:\05_待清理\旧残留\mnt'},
  @{s='E:\Users';                   d='E:\05_待清理\旧残留\Users'},
  @{s='E:\Ubuntu';                  d='E:\05_待清理\旧残留\Ubuntu'},
  @{s='E:\one';                     d='E:\05_待清理\待人工确认\one'},
  @{s='E:\shijian';                 d='E:\05_待清理\待人工确认\shijian'},
  @{s='E:\LJJ';                     d='E:\05_待清理\待人工确认\LJJ'}
)

$ok = 0; $fail = 0
foreach ($m in $moves) {
  $src = $m.s; $dst = $m.d
  if (-not (Test-Path -LiteralPath $src)) {
    "SKIP(源不存在): $src" | Out-File $logPath -Append -Encoding utf8
    continue
  }
  $parent = Split-Path $dst -Parent
  try { New-Item -ItemType Directory -Path $parent -Force -ErrorAction Stop | Out-Null } catch {
    "ERR(建目录失败): $parent -> $($_.Exception.Message)" | Out-File $logPath -Append -Encoding utf8
    $fail++; continue
  }
  if (Test-Path -LiteralPath $dst) {
    "SKIP(目标已存在): $dst" | Out-File $logPath -Append -Encoding utf8
    $fail++; continue
  }
  try {
    Move-Item -LiteralPath $src -Destination $dst -ErrorAction Stop
    "OK: $src -> $dst" | Out-File $logPath -Append -Encoding utf8
    $ok++
  } catch {
    "FAIL(被占用或错误): $src -> $($_.Exception.Message)" | Out-File $logPath -Append -Encoding utf8
    $fail++
  }
}
# Code 下的 zip 备份文件移到文档压缩包
$zipDst = 'E:\03_文档\项目备份压缩包'
New-Item -ItemType Directory -Path $zipDst -Force -ErrorAction SilentlyContinue | Out-Null
Get-ChildItem 'E:\Code' -File -Filter '*.zip' -ErrorAction SilentlyContinue | ForEach-Object {
  try { Move-Item -LiteralPath $_.FullName -Destination $zipDst -ErrorAction Stop; "OK(zip): $($_.FullName)" | Out-File $logPath -Append -Encoding utf8; $ok++ }
  catch { "FAIL(zip): $($_.FullName) -> $($_.Exception.Message)" | Out-File $logPath -Append -Encoding utf8; $fail++ }
}
"===== 完成: 成功 $ok 个, 失败/跳过 $fail 个 =====" | Out-File $logPath -Append -Encoding utf8
Write-Host "DONE ok=$ok fail=$fail"
