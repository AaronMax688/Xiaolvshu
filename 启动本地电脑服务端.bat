@echo off
chcp 65001 >nul
setlocal

title 效率书 · 本地电脑服务端（7x24）
cd /d "%~dp0"

:: 自动配置国内镜像源
if "%PUB_HOSTED_URL%"=="" set "PUB_HOSTED_URL=https://pub.flutter-io.cn"
if "%FLUTTER_STORAGE_BASE_URL%"=="" set "FLUTTER_STORAGE_BASE_URL=https://mirror.sjtu.edu.cn/flutter"

where dart >nul 2>nul
if errorlevel 1 (
    echo [错误] 未检测到 dart 命令，请确认已安装 Flutter/Dart 并加入系统 PATH。
    if not "%~1"=="--no-pause" pause
    exit /b 1
)

if not exist ".dart_tool\package_config.json" (
    echo [提示] 正在通过国内镜像初始化依赖...
    call flutter pub get
    if errorlevel 1 (
        echo [错误] 依赖初始化失败，请检查网络连接。
        if not "%~1"=="--no-pause" pause
        exit /b 1
    )
)

:: 可按需修改端口、巡检间隔（分钟）与数据目录
set "XLS_PORT=8787"
set "XLS_INTERVAL=20"
set "XLS_DATA_DIR=%~dp0.xiaolvshu_server"

echo [启动] 正在启动效率书本地电脑服务端（端口 %XLS_PORT%，每 %XLS_INTERVAL% 分钟自动巡检）...
echo [提示] 可通过环境变量 DEEPSEEK_API_KEY 或 "%XLS_DATA_DIR%\secrets.json" 配置模型密钥。
echo.

call dart run bin/xiaolvshu_server.dart --port %XLS_PORT% --interval %XLS_INTERVAL% --data-dir "%XLS_DATA_DIR%"
if errorlevel 1 (
    echo.
    echo [错误] 本地电脑服务端异常退出，请检查端口 %XLS_PORT% 是否被占用或查看上方报错日志。
)

if not "%~1"=="--no-pause" pause
exit /b %errorlevel%
