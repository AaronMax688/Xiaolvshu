@echo off
chcp 65001 >nul
setlocal enabledelayedexpansion

title 效率书（Xiaolvshu）一键启动与打包工具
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
echo          效率书（Xiaolvshu）一键启动与打包菜单
echo ============================================================
echo   当前目录：%CD%
echo   Pub 镜像：%PUB_HOSTED_URL%
echo   SDK 镜像：%FLUTTER_STORAGE_BASE_URL%
echo ------------------------------------------------------------
echo   [1] 启动效率书桌面端（Windows 界面，可一键开启本机服务端）
echo   [2] 仅启动本地电脑服务端（7x24 无界面模式，供手机端连接）
echo   [3] 运行到已连接的手机设备（USB 调试 / 模拟器）
echo   [4] 打包 Android 通用安装包（Release APK，全架构单包）
echo   [5] 打包 Android 瘦身安装包（按架构分包 --split-per-abi）
echo   [6] 查看 iOS 打包方式（macOS 本地脚本 / GitHub 云端打包）
echo   [7] 拉取依赖并运行静态检查 + 全部测试
echo   [0] 退出
echo ============================================================
echo.
set "choice="
set /p "choice=请输入选项数字并回车 [默认 1]: "
if "%choice%"=="" set "choice=1"

if "%choice%"=="1" goto run_windows
if "%choice%"=="2" goto run_server
if "%choice%"=="3" goto run_mobile
if "%choice%"=="4" goto build_android_fat
if "%choice%"=="5" goto build_android_split
if "%choice%"=="6" goto show_ios_guide
if "%choice%"=="7" goto run_test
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

:build_android_fat
echo.
echo [打包] 正在构建 Android 通用 Release APK（已配置阿里云 Maven 镜像）...
call flutter build apk --release
if errorlevel 1 (
    echo.
    echo [错误] Android APK 打包失败，请检查上方 Gradle / Android SDK 报错信息。
    echo [提示] 可先运行 flutter doctor 检查 Android toolchain 状态。
) else (
    echo.
    echo [成功] Android 通用安装包已生成：
    echo        %CD%\build\app\outputs\flutter-apk\app-release.apk
    if exist "build\app\outputs\flutter-apk" start "" explorer "build\app\outputs\flutter-apk"
)
echo.
pause
goto menu

:build_android_split
echo.
echo [打包] 正在构建 Android 分架构瘦身 Release APK（推荐发给真机安装，体积更小）...
call flutter build apk --release --split-per-abi
if errorlevel 1 (
    echo.
    echo [错误] Android 分架构 APK 打包失败，请检查上方报错信息。
) else (
    echo.
    echo [成功] Android 分架构安装包已生成（现代安卓手机一般安装 arm64-v8a 版本）：
    echo        %CD%\build\app\outputs\flutter-apk\
    if exist "build\app\outputs\flutter-apk" start "" explorer "build\app\outputs\flutter-apk"
)
echo.
pause
goto menu

:show_ios_guide
echo.
echo ============================================================
echo                 iOS 打包说明（Windows 平台提示）
echo ============================================================
echo Apple 限制 iOS 编译与签名必须使用 macOS 上的 Xcode 工具链，
echo 因此 Windows 本机无法直接生成 .ipa 文件，效率书已提供两种官方方案：
echo.
echo 【方案 A：无 Mac 电脑（推荐）—— GitHub Actions 免费云端打包】
echo   1. 打开你的 GitHub 仓库页面 -> 点击顶部 "Actions" 标签页；
echo   2. 在左侧选择 "Build Xiaolvshu (Android & iOS)" 工作流；
echo   3. 点击右侧 "Run workflow"（可选择 ios / android / all）即可在云端 Mac 自动构建；
echo   4. 构建完成后在页面底部的 Artifacts 下载 Xiaolvshu-iOS-unsigned.ipa（或推送 v* 标签自动打包）。
echo   工作流文件：%CD%\.github\workflows\build.yml
echo.
echo 【方案 B：有 Mac 电脑 —— macOS 一键打包脚本】
echo   在 macOS 终端进入仓库根目录，执行以下命令：
echo     chmod +x scripts/build_ios.sh
echo     ./scripts/build_ios.sh
echo   脚本支持：
echo     ./scripts/build_ios.sh --unsigned   （无需苹果开发者账号，生成无签名 .ipa）
echo     ./scripts/build_ios.sh --ipa        （需 Xcode 签名证书，生成正式 .ipa）
echo     ./scripts/build_ios.sh --run        （直接安装运行到连接的 iPhone / 模拟器）
echo ============================================================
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
