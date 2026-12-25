@echo off
chcp 65001 >nul
setlocal enabledelayedexpansion

title 效率书（Xiaolvshu）一键启动器
cd /d "%~dp0"

:: 自动配置国内镜像源，避免消耗国际流量或下载超时
if "%PUB_HOSTED_URL%"=="" set "PUB_HOSTED_URL=https://pub.flutter-io.cn"
if "%FLUTTER_STORAGE_BASE_URL%"=="" set "FLUTTER_STORAGE_BASE_URL=https://mirror.sjtu.edu.cn/flutter"

:: 检查基础工具链
where flutter >nul 2>nul
if errorlevel 1 (
    echo [错误] 未检测到 flutter 命令，请确认已安装 Flutter 并将其 bin 目录加入系统 PATH。
    pause
    exit /b 1
)

where dart >nul 2>nul
if errorlevel 1 (
    echo [错误] 未检测到 dart 命令，请检查 Flutter SDK 环境配置。
    pause
    exit /b 1
)

:: 首次运行若缺少依赖配置，自动通过国内镜像拉取
if not exist ".dart_tool\package_config.json" (
    echo [提示] 首次运行，正在通过国内镜像拉取依赖...
    call flutter pub get
    if errorlevel 1 (
        echo [错误] 依赖拉取失败，请检查网络连接或镜像源状态。
        pause
        exit /b 1
    )
)

:menu
cls
echo ============================================================
echo              效率书（Xiaolvshu）一键启动菜单
echo ============================================================
echo   当前目录：%CD%
echo   Pub 镜像：%PUB_HOSTED_URL%
echo   SDK 镜像：%FLUTTER_STORAGE_BASE_URL%
echo ------------------------------------------------------------
echo   [1] 启动效率书桌面端（Windows 界面，可一键开启本机服务端）
echo   [2] 仅启动本地电脑服务端（7x24 无界面模式，供手机端连接）
echo   [3] 运行到已连接的手机设备（USB 调试 / 模拟器）
echo   [4] 拉取依赖并运行静态检查 + 全部测试
echo   [0] 退出
echo ============================================================
echo.
set "choice="
set /p "choice=请输入选项数字并回车 [默认 1]: "
if "%choice%"=="" set "choice=1"

if "%choice%"=="1" goto run_windows
if "%choice%"=="2" goto run_server
if "%choice%"=="3" goto run_mobile
if "%choice%"=="4" goto run_test
if "%choice%"=="0" exit /b 0

echo.
echo [提示] 无效选项：%choice%，请重新输入。
timeout /t 2 >nul
goto menu

:run_windows
echo.
echo [启动] 正在构建并启动效率书 Windows 桌面端...
call flutter run -d windows
if errorlevel 1 (
    echo.
    echo [错误] Windows 桌面端启动失败，请查看上方日志排查（例如 Visual Studio C++ 桌面组件）。
)
echo.
pause
goto menu

:run_server
echo.
call "%~dp0启动本地电脑服务端.bat" --no-pause
echo.
pause
goto menu

:run_mobile
echo.
echo [检查] 正在扫描已连接的设备...
call flutter devices
echo.
echo [启动] 正在向移动设备安装并运行效率书...
call flutter run
if errorlevel 1 (
    echo.
    echo [错误] 移动端运行失败，请确认手机已开启 USB 调试并授权本机。
)
echo.
pause
goto menu

:run_test
echo.
echo [检查] 正在拉取依赖并执行静态分析与单元测试...
call flutter pub get
if errorlevel 1 (
    echo [错误] flutter pub get 失败。
    pause
    goto menu
)
call flutter analyze
if errorlevel 1 (
    echo [错误] flutter analyze 存在问题，请查看上方输出。
    pause
    goto menu
)
call flutter test
if errorlevel 1 (
    echo [错误] 部分单元测试未通过，请查看上方输出。
) else (
    echo.
    echo [成功] 静态检查与全部测试均已通过！
)
echo.
pause
goto menu
