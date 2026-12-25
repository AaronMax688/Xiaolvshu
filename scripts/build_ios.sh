#!/usr/bin/env bash
set -euo pipefail

# 效率书（Xiaolvshu）macOS 专用 iOS 一键构建与打包脚本
# 用法：
#   ./scripts/build_ios.sh              # 交互式菜单
#   ./scripts/build_ios.sh --unsigned   # 构建无签名 .ipa（无需苹果开发者账号，可供自签工具安装）
#   ./scripts/build_ios.sh --ipa        # 构建正式签名 .ipa（需已在 Xcode 中配置 Team 与签名证书）
#   ./scripts/build_ios.sh --run        # 直接在已连接的 iPhone 或 iOS 模拟器上运行

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_DIR="$(cd "${SCRIPT_DIR}/.." && pwd)"
cd "${PROJECT_DIR}"

if [[ "$(uname -s)" != "Darwin" ]]; then
  echo "[错误] 当前系统不是 macOS，无法在本地构建 iOS。"
  echo "[提示] Windows / Linux 用户请使用 GitHub Actions 工作流（.github/workflows/build.yml）进行云端 iOS 打包。"
  exit 1
fi

# 国内开发默认补齐镜像环境变量（如已自定义则保持原值）
export PUB_HOSTED_URL="${PUB_HOSTED_URL:-https://pub.flutter-io.cn}"
export FLUTTER_STORAGE_BASE_URL="${FLUTTER_STORAGE_BASE_URL:-https://mirror.sjtu.edu.cn/flutter}"

for cmd in flutter xcodebuild; do
  if ! command -v "${cmd}" >/dev/null 2>&1; then
    echo "[错误] 未找到命令：${cmd}。请确认已安装 Flutter 与 Xcode Command Line Tools。"
    exit 1
  fi
done

ensure_deps() {
  echo "[准备] 正在拉取 Flutter 依赖..."
  flutter pub get
  if [[ -f "ios/Podfile" ]] && command -v pod >/dev/null 2>&1; then
    echo "[准备] 正在同步 CocoaPods 依赖..."
    (cd ios && pod install)
  fi
}

build_unsigned_ipa() {
  ensure_deps
  echo "[构建] 正在编译 iOS Release（无签名模式 --no-codesign）..."
  flutter build ios --release --no-codesign

  local app_path="${PROJECT_DIR}/build/ios/iphoneos/Runner.app"
  if [[ ! -d "${app_path}" ]]; then
    echo "[错误] 未找到编译产物：${app_path}"
    exit 1
  fi

  local out_dir="${PROJECT_DIR}/build/ios/unsigned"
  local payload_dir="${out_dir}/Payload"
  local ipa_path="${out_dir}/Xiaolvshu-iOS-unsigned.ipa"

  rm -rf "${out_dir}"
  mkdir -p "${payload_dir}"
  cp -R "${app_path}" "${payload_dir}/"
  (cd "${out_dir}" && zip -qry "$(basename "${ipa_path}")" Payload)
  rm -rf "${payload_dir}"

  echo ""
  echo "[成功] 无签名 iOS 安装包已生成："
  echo "       ${ipa_path}"
  echo "[提示] 可通过 AltStore / SideStore / Sideloadly 等工具自签名安装到你的 iPhone。"
  open "${out_dir}" >/dev/null 2>&1 || true
}

build_signed_ipa() {
  ensure_deps
  echo "[构建] 正在构建正式签名 .ipa（请确保已在 Xcode 打开 ios/Runner.xcworkspace 配置签名团队）..."
  flutter build ipa --release
  local out_dir="${PROJECT_DIR}/build/ios/ipa"
  echo ""
  echo "[成功] 正式 iOS 安装包目录：${out_dir}"
  open "${out_dir}" >/dev/null 2>&1 || true
}

run_ios() {
  ensure_deps
  echo "[运行] 正在检测可用的 iOS 设备 / 模拟器..."
  flutter devices
  flutter run
}

case "${1:-}" in
  --unsigned)
    build_unsigned_ipa
    exit 0
    ;;
  --ipa)
    build_signed_ipa
    exit 0
    ;;
  --run)
    run_ios
    exit 0
    ;;
  -h|--help)
    echo "用法: ./scripts/build_ios.sh [--unsigned | --ipa | --run]"
    exit 0
    ;;
  "")
    ;;
  *)
    echo "[错误] 未知参数：$1"
    echo "用法: ./scripts/build_ios.sh [--unsigned | --ipa | --run]"
    exit 1
    ;;
esac

echo "============================================================"
echo "          效率书（Xiaolvshu）macOS iOS 一键打包脚本"
echo "============================================================"
echo "  [1] 构建无签名 .ipa（无需苹果开发者账号，可供自签安装）"
echo "  [2] 构建正式签名 .ipa（需在 Xcode 中配置签名证书）"
echo "  [3] 直接安装运行到已连接的 iPhone / iOS 模拟器"
echo "  [0] 退出"
echo "============================================================"
read -r -p "请输入选项数字并回车 [默认 1]: " choice
choice="${choice:-1}"

case "${choice}" in
  1) build_unsigned_ipa ;;
  2) build_signed_ipa ;;
  3) run_ios ;;
  0) exit 0 ;;
  *)
    echo "[错误] 无效选项：${choice}"
    exit 1
    ;;
esac
