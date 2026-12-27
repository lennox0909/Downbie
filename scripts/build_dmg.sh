#!/usr/bin/env zsh
set -euo pipefail

PROJECT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
APP_NAME="Downbie"
VERSION="${1:-1.14}"
DERIVED_DATA="/tmp/DownbieReleaseDerivedData"
STAGE_DIR="/tmp/DownbieDMGStage"
DIST_DIR="${PROJECT_DIR}/dist"
DMG_PATH="${DIST_DIR}/${APP_NAME}-${VERSION}.dmg"

echo "==> Building ${APP_NAME} (Release)..."
xcodebuild \
  -project "${PROJECT_DIR}/${APP_NAME}.xcodeproj" \
  -scheme "${APP_NAME}" \
  -configuration Release \
  -derivedDataPath "${DERIVED_DATA}" \
  CODE_SIGN_IDENTITY="-" \
  CODE_SIGNING_REQUIRED=NO \
  build

APP_BUNDLE="${DERIVED_DATA}/Build/Products/Release/${APP_NAME}.app"
if [[ ! -d "${APP_BUNDLE}" ]]; then
  echo "Error: ${APP_BUNDLE} not found" >&2
  exit 1
fi

echo "==> Staging DMG contents..."
rm -rf "${STAGE_DIR}"
mkdir -p "${STAGE_DIR}" "${DIST_DIR}"
cp -R "${APP_BUNDLE}" "${STAGE_DIR}/"
ln -s /Applications "${STAGE_DIR}/Applications"

cat > "${STAGE_DIR}/首次開啟說明.txt" <<'EOF'
Downbie 首次開啟說明
====================

由於此版本使用 ad-hoc 本機簽章且未經 Apple 公證（Notarization），
將 Downbie.app 拖曳至「應用程式（Applications）」資料夾後，
macOS 預設可能會阻擋開啟。

方法一（圖形介面）：
1. 先嘗試開啟一次 Downbie.app（若跳出警告請按「完成／取消」）。
2. 前往「系統設定 → 隱私權與安全性」。
3. 在畫面下方找到 Downbie 的阻擋訊息，點選「仍要打開」。

方法二（執行隨附腳本）：
1. 確認已將 Downbie.app 複製到「應用程式（Applications）」資料夾。
2. 對本 DMG 內的「解除首次開啟限制.command」按右鍵 →「打開」，即可自動移除隔離屬性。

方法三（終端機指令）：
在終端機執行：
  xattr -cr /Applications/Downbie.app
EOF

cat > "${STAGE_DIR}/解除首次開啟限制.command" <<'EOF'
#!/bin/zsh
set -euo pipefail

APP_PATH="/Applications/Downbie.app"
if [[ ! -d "${APP_PATH}" ]]; then
  echo "找不到 ${APP_PATH}"
  echo "請先將 Downbie.app 拖曳至「應用程式（Applications）」資料夾後再執行此腳本。"
  exit 1
fi

echo "正在移除隔離屬性：${APP_PATH} ..."
xattr -cr "${APP_PATH}"
echo "完成！現在可以正常開啟 Downbie.app。"
EOF
chmod +x "${STAGE_DIR}/解除首次開啟限制.command"

echo "==> Creating compressed DMG at ${DMG_PATH}..."
rm -f "${DMG_PATH}"
hdiutil create \
  -volname "${APP_NAME}" \
  -srcfolder "${STAGE_DIR}" \
  -ov \
  -format UDZO \
  "${DMG_PATH}"

rm -rf "${STAGE_DIR}"
echo "==> Done: ${DMG_PATH}"
ls -lh "${DMG_PATH}"
