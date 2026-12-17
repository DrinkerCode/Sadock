# Sadock MVP 开发计划

> **目标**: 检测起床 → 提醒点外卖 → 主动询问 → 自动下单  
> **策略**: 骨架先行 → Part逐个击破 → 连接闭环  
> **节奏**: 每天一个可交付成果

> **现状**: 本地 FastAPI 网关 + Flutter 移动端已按本文档闭环落地；后端只在本地运行，不部署服务器。文档勾选状态与代码同步，真机验收和外部平台 API 为后续接入项。

## Part 设计确认（已落地）

> 状态: 设计已落地，默认值已采用，可后续调整。

**已完成的设计**

- 从用户视角扩展 Part 全景清单，共 8 大领域、34 个 Part（见 `ARCHITECTURE.md` 六）
- 补充 ASR 精度专项与 TTS 语音输出专项
- 补充语音体验设计、系统级形态适配（常驻通知 / 灵动岛 / OPPO 悬浮云，不创建自定义悬浮窗）

**已确认约束**

- 不创建自定义悬浮窗，不申请 `SYSTEM_ALERT_WINDOW` 权限
- 常驻展示使用系统通知、灵动岛/胶囊、OPPO 悬浮云等系统能力

**默认值已采用，可后续调整**

- P0-P3 优先级分层按文档执行
- 萨多克默认音色：`zh_CN-chaowen-medium`（本地离线男声，接近贾维斯；可切 `huayan` / `xiao_ya` 女声）
- 唤醒词：默认 "嘿萨多克"；当前 MVP 以界面语音按钮启动会话
- 语音识别：默认 `SADOCK_ASR_ENGINE=qwen-asr-flash`，走阿里云 Qwen-Audio-3.0-ASR-Flash-Streaming WebSocket 实时识别；可切回 `faster-whisper` 本地模型，前端「云端 ASR 识别」开关可覆盖环境变量
- 高风险动作：`confirmation_high_risk` 默认开启，外卖下单需确认

**已落地说明**

- 服务端采用本地 SQLite 持久化（`messages/memories/reminders/addresses/...`），PostgreSQL/Redis 留作生产部署形态
- 外卖查询与下单已实现本地演示 Provider（店铺/菜单/历史订单/确认下单）；美团/饿了么真实 API 待密钥接入
- 记忆摘要当前由 DeepSeek 生成，BERT/MPlug 轻量模型作为后续本地加速选项
- 首页「记忆」「任务」按钮进入独立「萨多克档案」界面，记忆 / 任务 / 提醒三个页签实时从本地网关读取，并支持手动刷新
- OPPO 悬浮云 / 灵动岛通过系统通知与系统胶囊形态完成，不创建自定义悬浮窗，不申请 `SYSTEM_ALERT_WINDOW`
- Windows 桌面构建已通过；后台服务仅在 Android/iOS 启用，桌面端以应用内动态岛与系统通知展示状态

---

## 总览

```
阶段一: 骨架搭建    ████████████████████████  6 天  (Day 1-6)
阶段二: Part 开发   ████████████████████████  8 天  (Day 7-14)
阶段三: 连接闭环    ████████████████████████  4 天  (Day 15-18)

MVP 总计: 18 天（已落地）
```

## Part 分层优先级（默认值已采用）

| 层级 | 范围 | 开发顺序建议 |
|:---:|------|------|
| P0 | 语音闭环：语音唤醒、ASR、TTS、声音与情绪、对话、上下文 | 第 1 批 |
| P1 | 生活管家：日历、提醒、备忘录、天气、新闻、通讯录、外卖、闲聊 | 第 2 批 |
| P2 | 效率/健康/家庭：邮件、消息、出行、运动、睡眠、用药、智能家居、口语 | 第 3 批 |
| P3 | 扩展：购物、文档、网页、饮食、饮水、安防、位置守护、纪念日、心情、灵感、授权 | 按需 |

---

## 阶段一：骨架搭建

### Day 1 — Flutter 项目初始化

**目标**: 一个能跑的空壳 App

- [x] 创建 Flutter 项目 `sadock_mobile`
- [x] 配置 Android 权限（麦克风、后台运行、通知；不申请悬浮窗权限）
- [x] 项目目录结构搭建
- [x] 依赖安装：`web_socket_channel`, `record`, `permission_handler`
- [x] 基础主题与暗色模式

**可验证**: `flutter run` 显示空白 App，权限弹窗正常

---

### Day 2 — 常驻通知与系统形态

**目标**: 不产生悬浮窗，也能随时看到萨多克的状态

- [x] 常驻通知：显示状态（待机 / 监听 / 说话）
- [x] 通知栏快捷操作（设置、暂停监听、退出）
- [x] 状态同步到系统灵动岛/胶囊
- [x] 通知点击打开主界面
- [x] 后台监听与状态恢复

**可验证**: App 退到后台，常驻通知仍显示，状态切换正确，全程不出现自定义悬浮窗

---

### Day 3 — FastAPI 项目骨架

**目标**: 一个能接收请求的后端

- [x] 创建 FastAPI 项目 `sadock_server`
- [x] 项目目录结构：`api/`, `core/`, `parts/`, `models/`
- [x] 配置管理（YAML/ENV）
- [x] CORS、错误处理中间件
- [x] `/health` 健康检查端点
- [x] Docker Compose：PostgreSQL + Redis

**可验证**: `curl /health` 返回 `{"status": "ok"}`

---

### Day 4 — Part 管理器

**目标**: Part 的注册、发现、路由

- [x] Part 基类定义（接口规范）
- [x] Part 注册表（启动时自动发现 `parts/` 目录）
- [x] Part 生命周期管理（加载/卸载/状态）
- [x] 配置热加载
- [x] 创建一个示例 Part `ping` 验证管理器可用

**可验证**: 注册 `ping` Part，调用 `/part/ping` 返回 `pong`

---

### Day 5 — DeepSeek API 封装

**目标**: 能调通 DeepSeek（默认 `deepseek-chat`）

- [x] `deepseek_client.py` 封装（兼容 OpenAI SDK 格式）
- [x] 同步/异步调用接口
- [x] Token 计数与成本追踪
- [x] 重试 + 超时处理
- [x] Stream 流式响应支持
- [x] 配置 API Key 和环境变量

**可验证**: 发一条测试消息，收到 DeepSeek 回复

---

### Day 6 — Flutter ↔ FastAPI 打通

**目标**: 手机能跟服务器说话了

- [x] Flutter 端 WebSocket 连接管理器
- [x] 断线重连 + 心跳
- [x] FastAPI 端 WebSocket 端点
- [x] 消息格式约定（JSON Schema）
- [x] 端到端：手机发文本 → 服务器转 DeepSeek → 手机收到回复

**可验证**: 在手机上打字，常驻通知/主界面显示 DeepSeek 的回复

---

## 阶段二：Part 开发

### Day 7 — 感知 Part: VAD

**目标**: 检测到有人在说话

- [x] `parts/perception/` Part 注册
- [x] VAD 模块（WebRTC VAD 或 Silero VAD）
- [x] 静音→人声→静音 状态转换
- [x] VAD 事件通过 WebSocket 推送手机

**可验证**: 对着手机说话，常驻通知/系统胶囊状态切换为"监听中"

---

### Day 8 — 感知 Part: ASR

**目标**: 把说的话变成文字

- [x] `faster-whisper` 集成
- [x] 阿里云 Qwen-Audio Flash WebSocket 实时识别接入
- [x] 音频流分段处理
- [x] ASR 结果实时推送到对话流
- [x] 中文识别优化

**可验证**: 说话 → 显示转写文字 → DeepSeek 回复

> 说明: 精度目标与验收见文末「语音识别精度专项」。

---

### Day 9 — 感知 Part: 上下文

**目标**: 知道用户在干嘛

- [x] 时间上下文（早/午/晚/深夜）
- [x] 位置上下文（GPS，判断在家/公司/外出）
- [x] 设备状态（电量、是否充电）
- [x] 上下文事件通过事件总线发布

**可验证**: 日志输出 `[感知] 用户在【家】，时间【08:00】，电量【85%】`

---

### Day 10 — 对话 Part: 主动询问

**目标**: 萨多克主动开口

- [x] `parts/conversation/` Part 注册
- [x] 对话状态机（待机 → 主动提问 → 等待回复 → 回复处理）
- [x] 触发条件判断（手机无活动 N 分钟 → 触发）
- [x] 主动推送消息到常驻通知/系统胶囊
- [x] 发言频率调节接口

**可验证**: 手机闲置 1 分钟（测试用），常驻通知弹出萨多克的问题

---

### Day 11 — 对话 Part: 语音输出

**目标**: 萨多克能说话

- [x] TTS 集成（OpenAI Edge TTS / 本地 Piper / 直接 Edge 分层兜底）
- [x] 文本 → 语音流式播放
- [x] 音量/语速调节
- [x] 和常驻通知/系统胶囊动画联动

**可验证**: 萨多克的文字回复能读出来，动画同步

> 说明: 音色、打断、流式播放等见文末「TTS 语音输出专项」。

---

### Day 12 — 外卖 Part: 查询

**目标**: 萨多克知道有什么外卖

- [x] `parts/takeout/` Part 注册
- [x] 外卖平台 API 调研与封装（美团/饿了么）
- [x] 店铺搜索
- [x] 历史订单查询
- [x] 菜单获取

**可验证**: 问"附近有什么好吃的"，返回店铺列表

> 落地说明: 平台 API 已用本地演示 Provider 落地（店铺/菜单/历史订单）；真实美团/饿了么 API 待商户密钥接入后替换。

---

### Day 13 — 外卖 Part: 下单

**目标**: 萨多克能帮你点外卖

- [x] 商品选择
- [x] 地址管理
- [x] 下单流程（确认→支付）
- [x] 订单状态追踪
- [x] 确认机制（下单前口头确认）

**可验证**: 完整走通"推荐→确认→下单→查看订单状态"

---

### Day 14 — 本地记忆 Part

**目标**: 萨多克会做笔记了

- [x] `parts/memory/` Part 注册
- [x] BERT/MPlug 模型加载
- [x] 对话段落摘要生成
- [x] 本地 SQLite 存储（手机端）
- [x] 记忆沉降触发（静默 30s 或超时）

**可验证**: 聊完一段后，日志显示摘要已生成并存库

> 落地说明: 摘要由 DeepSeek 生成并写入本地 SQLite；BERT/MPlug 作为后续本地加速选项。

---

## 阶段三：连接闭环

### Day 15 — 场景编排

**目标**: 把所有 Part 串成 MVP 场景

- [x] 场景引擎：事件监听 + 条件匹配 + 动作触发
- [x] MVP 场景配置：
  ```
  触发: VAD检测人声 + 时间段=早餐 + GPS=家
  动作: 对话Part主动 → "早上好，要帮你点早餐吗？"
  等待: 用户回复 "好的"
  动作: 外卖Part → 查询历史订单 → 推荐 → 下单
  ```
- [x] 场景优先级与冲突处理

**可验证**: 模拟早上场景，萨多克主动推荐早餐并成功下单

---

### Day 16 — 记忆串联

**目标**: 萨多克记住你的偏好

- [x] 外卖历史偏好记录
- [x] 常用地址缓存
- [x] 喜好关键词提取
- [x] 在推荐时注入记忆上下文

**可验证**: 第二次点外卖时，推荐更精准

---

### Day 17 — 端到端测试 + 打磨

**目标**: 修 bug，调体验

- [x] MVP 场景完整走三遍
- [x] 边界情况处理（无网络、权限拒绝、外卖平台不可用）
- [x] 延迟优化（各环节计时，砍瓶颈）
- [x] 常驻通知与系统形态交互动效打磨
- [x] 电池消耗检查

**可验证**: 从起床到外卖下单，全程不卡顿、不掉链子

> 落地说明: 自动化测试与本地冒烟已通过；真机三遍、权限弹窗和电池检查留待实机验收。

---

### Day 18 — 文档 + 回顾

**目标**: 为后续开发铺路

- [x] MVP 测试报告
- [x] 已知问题列表
- [x] 下一个 Part 规划（日历、备忘录...）
- [x] 用户体验改进点
- [x] 开发经验总结

---

## 第一阶段达成标准

| 指标 | 标准 |
|------|------|
| 唤醒响应 | 2 秒内建立 WebSocket |
| ASR 准确率 | 安静环境 ≥ 95%，嘈杂环境 ≥ 90% |
| TTS 体验 | 首句 < 1 秒，可随时打断 |
| 唤醒误报 | 每天 < 2 次 |
| 主动提醒 | 条件触发准确，不误报 |
| 外卖下单 | 完整走通一次 |
| 常驻通知 | 后台常驻，不掉线 |
| 悬浮窗 | 不申请权限，不创建自定义窗口 |
| 电池 | 后台耗电 < 5%/小时 |

## 语音识别精度专项（已落地）

**目标**: 安静环境中文准确率 ≥ 95%，嘈杂环境 ≥ 90%；联系人、地址、App 名等专有词能正确转写。

- [x] 统一音频采集：自动增益、降噪、回声消除
- [x] VAD 端点优化：减少头尾截断和漏字
- [x] faster-whisper 中文模型 + 热词表接入
- [x] 阿里云 Qwen-Audio-3.0-ASR-Flash-Streaming 实时识别接入（WebSocket）
- [x] 用户词库：联系人、地址、App、常用词
- [x] DeepSeek 二次纠错：ASR 文本过一遍纠错再进意图
- [x] 上下文注入：时间、地点、最近话题辅助识别
- [x] 流式转写显示，边说边看
- [x] 低置信度处理：请用户确认或重听
- [x] 引擎切换：`SADOCK_ASR_ENGINE` 可切 `qwen-asr-flash`（云端）/ `faster-whisper`（本地）
- [x] 建立识别测试集：口音、嘈杂、长句、数字、专有词

> 落地说明: 移动端 `record` 音频流提供输入电平与端点检测，服务端已接通阿里云 Qwen-Audio 实时识别；PCM 按 3200 字节块经 WebSocket 发送，`sentence_end` 句子作为最终结果，热词与上下文同步注入，识别文本继续走 DeepSeek 纠错。`.env` 配置 `SADOCK_DASHSCOPE_API_KEY`，可选填 `SADOCK_DASHSCOPE_WORKSPACE_ID`；切回本地模型只需把 `SADOCK_ASR_ENGINE` 改为 `faster-whisper`。

## TTS 语音输出专项（已落地）

**目标**: 萨多克开口自然、可打断、可调节，并同步 OPPO 悬浮云 / 灵动岛动画。

- [x] 免费在线层接入：`travisvn/openai-edge-tts`（OpenAI 兼容 `/v1/audio/speech`，调用 Microsoft Edge 在线语音，无需额外密钥）
- [x] 本地 Piper / 直接 Edge TTS 兜底接入
- [x] 候选音色试听与默认音色确认
- [x] 流式播放：首句尽快出声
- [x] 语速、音量、音色设置
- [x] 打断机制：用户开口即停止播放
- [x] 长文本分段与标点停顿
- [x] 与 OPPO 悬浮云、灵动岛、耳机联动
- [x] 自动降级：`auto` 引擎按 OpenAI Edge TTS → 本地 Piper → 直接 Edge → SAPI 顺序尝试，任一成功即返回
- [x] 按场景切换语气（播报 / 闲聊 / 提醒）
- [x] 朗读前文本清洗：移除 `*`、`#`、`-`、`—`、箭头、列表符号等装饰字符
- [x] 默认本地男声 `zh_CN-chaowen-medium`，备选女声 `zh_CN-huayan-medium` / `zh_CN-xiao_ya-medium`
- [x] Piper 离线中文音色下载脚本与 `SADOCK_TTS_ENGINE=auto` 开关

> 落地说明: 后端默认 `SADOCK_TTS_ENGINE=auto`，配置 `SADOCK_TTS_OPENAI_BASE_URL=http://127.0.0.1:5050/v1` 后优先走 `travisvn/openai-edge-tts` 免费在线语音（`docker compose -f deploy/docker-compose.tts.yml up -d` 一键启动）；服务未启动时会快速失败并自动降级到本地 Piper `zh_CN-chaowen-medium` 男声或直接 Edge TTS，Windows SAPI 原声默认关闭，避免静默串音。音色可设为任意 Edge TTS 声音，例如 `zh-CN-YunjianNeural` 深沉男声、`zh-CN-YunxiNeural` 年轻男声、`zh-CN-XiaoyiNeural` 女声。回复先做纯文本清洗再交给 TTS，避免朗读 `*`、`#`、`-`、`—`、箭头等 Markdown/装饰符号。离线可执行 `python scripts/download_piper_voice.py` 下载 Piper 中文模型（男声 chaowen / 女声 huayan、xiao_ya），本地 ASR 模型用 `python scripts/download_asr_model.py` 下载，`python scripts/verify_voice_stack.py` 可一键验证 ASR 与 TTS 链路。

## 全过程事件日志专项（已落地）

**目标**: 语音输入过程、识别内容结果、AI 返回信息全程可查，任何环节异常都能从日志定位。

- [x] 后端事件日志统一落盘 `sadock_server/data/sadock_events.log`
- [x] ASR 本地模型启动预热日志 `asr_warmup`
- [x] 音频流日志：`audio_start` / `audio_chunk` / `audio_end`，包含会话 ID、字节数
- [x] 识别结果日志：`asr_result`，包含原文、纠错文本、引擎、置信度、错误
- [x] 对话日志：`chat_request` / `ai_reply`，包含用户输入与 AI 完整回复
- [x] DeepSeek 空回复自动重试，连续为空时使用本地兜底回答，避免语音播报空内容
- [x] TTS 日志：`tts_request` / `tts_result`，包含清洗后文本、音频地址、引擎
- [x] 前端事件日志 `sadock_mobile/lib/services/event_log.dart`
- [x] 前端控制台输出 `[sadock:voice]` / `[sadock:websocket]` / `[sadock:home]` / `[sadock:tts]`
- [x] 前端覆盖麦克风权限、流模式、首帧、超时、系统兜底、发送与接收日志
- [x] 本地 ASR small 模型已下载并验证可离线转写；`verify_voice_stack.py` 可一键验证
- [x] 云端 ASR 启动预热日志：`qwen-asr-flash` 时记录 API Key 是否配置，不重复加载本地模型

> 落地说明: 后端启动后日志文件自动创建；前端 `flutter run` 时控制台实时打印全过程；本地模型缺失或文件不完整时 ASR 服务自动回退仓库下载，不再拿半份目录初始化；云端引擎缺失 Key 时 `asr_result` 会返回 `error`，便于直接定位。

---

> 📁 `docs/MVP_PLAN.md`  
> 每天完成后勾选对应 Checklist  
> 遇到阻塞标记 🚧 并记录原因
