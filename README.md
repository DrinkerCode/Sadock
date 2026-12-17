# Sadock · 萨多克 AI 个人管家

> 主动感知、被动发声的 AI 个人管家（Flutter + Python）

## 简介
以“沉默的观察者，只在必要时开口”为理念的 AI 个人管家：Flutter 移动端 + Python 服务端（DeepSeek 对话、语音、记忆）+ g2pW 中文拼音模型。

## 功能与内容
- sadock_mobile Flutter 客户端（Android/iOS/Windows/Web）
- sadock_server Python 服务端（memory / voice / deepseek 等）
- g2pW 中文多音字拼音模型
- 架构设计文档 docs/ARCHITECTURE.md

## 技术栈
Flutter、Dart、Python、FastAPI、DeepSeek

## 目录结构
```text
Sadock/
├── data/
├── docs/
├── g2pW/
├── sadock_mobile/
├── sadock_server/
├── .gitignore
├── 整理E盘.ps1
├── E盘文件分类报告.md
├── E盘整理日志.txt
├── E盘整理完成报告.md
```

## 运行说明
sadock_server 按 requirements.txt 安装后启动；sadock_mobile 使用 flutter run

## 备注
已剔除 .env、数据库、模型权重（model.bin / onnx）与构建产物。
本仓库由本地项目整理后上传：已剔除 node_modules、虚拟环境、构建产物、模型权重、数据库等大文件，敏感配置（.env、API Key、口令）已移除或脱敏。
