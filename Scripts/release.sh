#!/usr/bin/env bash
#
# Unseen → DMG，一条命令。
#
#   ./Scripts/release.sh --dry-run       # 查看下一个版本和目标文件，不写入
#   ./Scripts/release.sh                 # 版本 patch +1，通用二进制，签名，出 DMG
#   VERSION=2.0.0 ./Scripts/release.sh   # 手动指定版本（必须比当前大）
#   KEEP_DMGS=0 ./Scripts/release.sh     # 不清理旧 DMG（默认只保留最新 3 个）
#   CODESIGN_IDENTITY="..." ...          # 指定签名证书（默认用钥匙串里第一个）
#
# 产物：
#   dist/Unseen-<版本>.dmg   分发包（卷名 Unseen，内含 App + Applications 软链）
#   dist/Unseen.app          本机可直接运行的通用 App
#
# 版本号唯一来源是 Resources/Info.plist；校验通过后才更新源码中的版本号。
# 流程：通用构建（arm64 + x86_64）→ 组 Unseen.app → 签名 → staging → DMG →
#       校验签名/架构/卷名 → 清理 staging → 报告大小和 SHA-256。
#
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT"

APP_NAME="Unseen"
PRODUCT="Unseen"
DISPLAY_NAME="Unseen"
BUNDLE_ID="com.hexyans.unseen"
PLIST="$ROOT/Resources/Info.plist"
ICON="$ROOT/Resources/AppIcon.icns"
DIST="$ROOT/dist"
APP="$DIST/$APP_NAME.app"
DRY_RUN=0

KEEP_DMGS="${KEEP_DMGS:-3}"

usage() {
  # 打印文件头部的注释块（到第一行非注释为止）。
  awk 'NR > 2 && /^#/ { sub(/^# ?/, ""); print; next } NR > 2 { exit }' "${BASH_SOURCE[0]}"
}

for arg in "$@"; do
  case "$arg" in
    --help|-h)    usage; exit 0 ;;
    --dry-run)    DRY_RUN=1 ;;
    *)            echo "unknown argument: $arg (try --help)" >&2; exit 2 ;;
  esac
done

die()  { echo "error: $*" >&2; exit 1; }
step() { echo; echo "==> $*"; }
note() { echo "    $*"; }

WORK=""
LOCK=""
MOUNTED_VOLUME=""
MOUNT_POINT=""
INSTALLING=0
PUBLISHED=0

cleanup() {
  local status=$?
  trap - EXIT INT TERM
  set +e
  if [ -n "$MOUNTED_VOLUME" ]; then
    hdiutil detach "$MOUNTED_VOLUME" >/dev/null 2>&1
  fi
  if [ -n "$MOUNT_POINT" ]; then rmdir "$MOUNT_POINT" 2>/dev/null; fi

  if [ -n "$WORK" ] && [ "$PUBLISHED" -eq 0 ]; then
    # 同名文件可能是之前的正式包。仅撤销本次创建的硬链接。
    if [ "$DMG" -ef "$WORK/image.dmg" ]; then rm -f "$DMG"; fi
    if [ "$INSTALLING" -eq 1 ] && [ -d "$APP" ]; then
      mv "$APP" "$WORK/failed.app" || {
        echo "error: automatic rollback failed; retained $WORK" >&2
        WORK=""
      }
    fi
    if [ -n "$WORK" ] && { [ -e "$WORK/previous.app" ] || [ -L "$WORK/previous.app" ]; }; then
      mv "$WORK/previous.app" "$APP" || {
        echo "error: recover the previous app from $WORK/previous.app" >&2
        WORK=""
      }
    fi
  fi
  if [ -n "$WORK" ]; then rm -rf "$WORK"; fi
  if [ -n "$LOCK" ]; then rmdir "$LOCK"; fi
  exit "$status"
}
trap cleanup EXIT
trap 'exit 130' INT TERM

# ---------------------------------------------------------------------------
# 1. 环境与版本
# ---------------------------------------------------------------------------
step "check"
command -v swift >/dev/null 2>&1 || die "swift not found (install Xcode Command Line Tools)"
command -v hdiutil >/dev/null 2>&1 || die "hdiutil not found"
[ -f "$PLIST" ] || die "missing $PLIST"
[ -f "$ICON" ] || die "missing $ICON"

[[ "$KEEP_DMGS" =~ ^[0-9]+$ ]] || die "KEEP_DMGS must be a non-negative integer"
if [ "$DRY_RUN" -eq 0 ]; then
  mkdir -p "$DIST"
  mkdir "$DIST/.release-lock" 2>/dev/null || die "cannot lock dist; another release may be running"
  LOCK="$DIST/.release-lock"
fi
SHORT="$(plutil -extract CFBundleShortVersionString raw "$PLIST")"
BUILD="$(plutil -extract CFBundleVersion raw "$PLIST")"
[[ "$SHORT" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || die "CFBundleShortVersionString '$SHORT' is not x.y.z"
[[ "$BUILD" =~ ^[0-9]+$ ]] || die "CFBundleVersion '$BUILD' is not an integer"

if [ -n "${VERSION:-}" ]; then
  [[ "$VERSION" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || die "VERSION='$VERSION' is not x.y.z"
  NEW_SHORT="$VERSION"
  if [ "$(printf '%s\n%s\n' "$SHORT" "$NEW_SHORT" | sort -V | tail -1)" != "$NEW_SHORT" ] \
     || [ "$NEW_SHORT" = "$SHORT" ]; then
    die "VERSION=$NEW_SHORT must be greater than the current $SHORT"
  fi
else
  IFS=. read -r MAJOR MINOR PATCH <<< "$SHORT"
  NEW_SHORT="${MAJOR}.${MINOR}.$((10#$PATCH + 1))"
fi
NEW_BUILD=$((10#$BUILD + 1))
DMG="$DIST/$APP_NAME-$NEW_SHORT.dmg"

if [ -e "$DMG" ] || [ -L "$DMG" ]; then die "$DMG already exists; choose a higher version"; fi
note "version: $SHORT ($BUILD) -> $NEW_SHORT ($NEW_BUILD)"

# ---------------------------------------------------------------------------
# 2. 在本次构建的独立目录准备版本和产物
# ---------------------------------------------------------------------------
if [ "$DRY_RUN" -eq 1 ]; then
  note "target: $DMG"
  exit 0
fi
step "prepare Info.plist"
WORK="$(mktemp -d "$DIST/.release.XXXXXXXX")"
STAGE="$WORK/staging"
PLIST_TMP="$WORK/Info.plist"
cp "$PLIST" "$WORK/original.plist"

# 只改两个版本字符串，保留 key 顺序和注释（plutil -replace 会重排整个文件）。
awk -v short="$NEW_SHORT" -v build="$NEW_BUILD" '
  function set_version(v) { sub(/<string>[^<]*<\/string>/, "<string>" v "</string>") }
  prev ~ /<key>CFBundleShortVersionString<\/key>/ { set_version(short) }
  prev ~ /<key>CFBundleVersion<\/key>/            { set_version(build) }
  { print; prev = $0 }
' "$PLIST" > "$PLIST_TMP"
if [ "$(plutil -extract CFBundleShortVersionString raw "$PLIST_TMP" 2>/dev/null || true)" != "$NEW_SHORT" ] \
   || [ "$(plutil -extract CFBundleVersion raw "$PLIST_TMP" 2>/dev/null || true)" != "$NEW_BUILD" ]; then
  die "could not rewrite the version keys in $PLIST"
fi
plutil -lint "$PLIST_TMP" >/dev/null
note "$NEW_SHORT (build $NEW_BUILD)"

# ---------------------------------------------------------------------------
# 3. 通用构建
# ---------------------------------------------------------------------------
step "universal build (arm64 + x86_64)"
export CLANG_MODULE_CACHE_PATH="${CLANG_MODULE_CACHE_PATH:-$ROOT/.build/caches/clang}"
export SWIFTPM_MODULECACHE_OVERRIDE="$CLANG_MODULE_CACHE_PATH"
mkdir -p "$CLANG_MODULE_CACHE_PATH"

SWIFT_BUILD=(swift build -c release --arch arm64 --arch x86_64 --disable-sandbox)
"${SWIFT_BUILD[@]}" 2>&1 | tail -n 3
BIN="$("${SWIFT_BUILD[@]}" --show-bin-path)/$PRODUCT"
[ -x "$BIN" ] || die "build produced no binary at $BIN"
ARCHS="$(lipo -archs "$BIN")"
case "$ARCHS" in
  *arm64*x86_64*|*x86_64*arm64*) note "archs: $ARCHS" ;;
  *) die "expected a universal binary, got: $ARCHS" ;;
esac

# ---------------------------------------------------------------------------
# 4. 组装 .app 并签名
# ---------------------------------------------------------------------------
sign_app() {
  local target="$1" identity
  identity="${CODESIGN_IDENTITY:-}"
  if [ -z "$identity" ]; then
    identity="$(security find-identity -v -p codesigning 2>/dev/null \
      | sed -n 's/.*"\(.*\)".*/\1/p' | head -1)"
  fi
  if [ -n "$identity" ] && codesign --force --deep --sign "$identity" --timestamp=none "$target" >/dev/null 2>&1; then
    note "signed with: $identity"
    return 0
  fi
  if [ -n "$identity" ]; then
    echo "warning: signing with '$identity' failed; falling back to ad-hoc" >&2
  fi
  codesign --force --deep --sign - --timestamp=none "$target" >/dev/null 2>&1 \
    || die "code signing failed"
  note "signed: ad-hoc (Accessibility grants must be re-added after each install)"
}

step "assemble $APP_NAME.app"
STAGED_APP="$STAGE/$APP_NAME.app"
mkdir -p "$STAGED_APP/Contents/MacOS" "$STAGED_APP/Contents/Resources"
cp "$BIN" "$STAGED_APP/Contents/MacOS/$APP_NAME"
cp "$PLIST_TMP" "$STAGED_APP/Contents/Info.plist"
printf 'APPL????' > "$STAGED_APP/Contents/PkgInfo"
# Assemble the Icon Composer document from the original transparent artwork.
# Both standard appearances use the system dark background.
ICON_BUILD="$WORK/icon"
mkdir -p "$ICON_BUILD/AppIcon.icon/Assets"
cp "$ROOT/Resources/AppIcon.json" "$ICON_BUILD/AppIcon.icon/icon.json"
cp "$ROOT/Resources/AppIcon.svg" "$ICON_BUILD/AppIcon.icon/Assets/"
xcrun actool "$ICON_BUILD/AppIcon.icon" --platform macosx --target-device mac \
  --minimum-deployment-target "$(plutil -extract LSMinimumSystemVersion raw "$PLIST")" \
  --app-icon AppIcon --output-partial-info-plist "$ICON_BUILD/partial.plist" \
  --compile "$STAGED_APP/Contents/Resources" --output-format human-readable-text
[ -s "$STAGED_APP/Contents/Resources/Assets.car" ] || die "missing native app icon"
# Keep the transparent menu bar and legacy icon in place of actool's flattened copy.
cp "$ICON" "$STAGED_APP/Contents/Resources/AppIcon.icns"
mkdir -p "$STAGED_APP/Contents/Resources/PrivacyWallpapers"
cp "$ROOT/Resources/PrivacyWallpapers/"{portrait,wide,standard}.png "$STAGED_APP/Contents/Resources/PrivacyWallpapers/"
xattr -cr "$STAGED_APP" 2>/dev/null || true
chmod +x "$STAGED_APP/Contents/MacOS/$APP_NAME"

sign_app "$STAGED_APP"
codesign --verify --deep --strict --all-architectures "$STAGED_APP" \
  || die "code signature verification failed"

# 身份不变量逐条核对（防止发出去的包名字/ID 漂移）。
APP_PLIST="$STAGED_APP/Contents/Info.plist"
check() { # key expected
  local actual
  actual="$(plutil -extract "$1" raw "$APP_PLIST")"
  [ "$actual" = "$2" ] || die "$1 changed: expected '$2', got '$actual'"
  note "$1 = $actual"
}
check CFBundleShortVersionString "$NEW_SHORT"
check CFBundleVersion "$NEW_BUILD"
check CFBundleName "$DISPLAY_NAME"
check CFBundleDisplayName "$DISPLAY_NAME"
check CFBundleIdentifier "$BUNDLE_ID"
check CFBundleExecutable "$APP_NAME"
check CFBundleIconFile "AppIcon"
check CFBundleIconName "AppIcon"

# ---------------------------------------------------------------------------
# 5. 准备 DMG 内容：app + Applications 软链
# ---------------------------------------------------------------------------
step "stage DMG contents"
ln -s /Applications "$STAGE/Applications"

note "$(basename "$STAGE")/"

# ---------------------------------------------------------------------------
# 6. 打 DMG 并校验
# ---------------------------------------------------------------------------
step "create DMG"
hdiutil create -volname "$DISPLAY_NAME" -srcfolder "$STAGE" -format UDZO "$WORK/image.dmg" >/dev/null
hdiutil verify "$WORK/image.dmg" >/dev/null || die "hdiutil verify failed"
note "hdiutil verify: VALID"

# 挂到私有挂载点校验卷名和内容。不挂到 /Volumes 是为了避开同名的旧卷
# （比如桌面上还开着一个 Unseen 的 DMG，系统会把新卷命名成 “Unseen 1”）。
MOUNT_POINT="$(mktemp -d -t unseen-dmg)"
hdiutil attach "$WORK/image.dmg" -readonly -nobrowse -noautoopen -mountpoint "$MOUNT_POINT" >/dev/null \
  || die "could not mount $DMG"
MOUNTED_VOLUME="$MOUNT_POINT"
VOLUME_NAME="$(diskutil info -plist "$MOUNT_POINT" 2>/dev/null \
  | plutil -extract VolumeName raw - 2>/dev/null || true)"
[ "$VOLUME_NAME" = "$DISPLAY_NAME" ] \
  || die "DMG volume name changed: expected '$DISPLAY_NAME', got '${VOLUME_NAME:-?}'"
MOUNTED_APP="$MOUNT_POINT/$APP_NAME.app"
[ -d "$MOUNTED_APP" ] || die "$APP_NAME.app is missing from the DMG"
cmp -s "$APP_PLIST" "$MOUNTED_APP/Contents/Info.plist" \
  || die "Info.plist in the DMG does not match the staged app"
cmp -s "$STAGED_APP/Contents/MacOS/$APP_NAME" "$MOUNTED_APP/Contents/MacOS/$APP_NAME" \
  || die "executable in the DMG does not match the signed app"
cmp -s "$ICON" "$MOUNTED_APP/Contents/Resources/AppIcon.icns" \
  || die "AppIcon.icns in the DMG does not match Resources/AppIcon.icns"
for file in portrait.png wide.png standard.png; do
  cmp -s "$ROOT/Resources/PrivacyWallpapers/$file" "$MOUNTED_APP/Contents/Resources/PrivacyWallpapers/$file" \
    || die "Privacy wallpaper mismatch in the DMG: $file"
done
[ -L "$MOUNT_POINT/Applications" ] && [ "$(readlink "$MOUNT_POINT/Applications")" = /Applications ] \
  || die "Applications link is missing or invalid"
codesign --verify --deep --strict --all-architectures "$MOUNTED_APP" \
  || die "DMG app signature verification failed"
note "volume name = $VOLUME_NAME, signed app and Applications link verified"
hdiutil detach "$MOUNT_POINT" >/dev/null
MOUNTED_VOLUME=""

# ---------------------------------------------------------------------------
# 7. 发布已校验的产物。旧版 App 保留到版本文件成功替换为止。
# ---------------------------------------------------------------------------
step "publish"
if [ -e "$APP" ] || [ -L "$APP" ]; then mv "$APP" "$WORK/previous.app"; fi
INSTALLING=1
mv "$STAGED_APP" "$APP"
codesign --verify --deep --strict "$APP" || die "local copy lost its signature"
cmp -s "$PLIST" "$WORK/original.plist" || die "Info.plist changed during the build"
# 硬链接在同一卷上一次创建，重名时不会覆盖其他进程写入的 DMG。
ln "$WORK/image.dmg" "$DMG" || die "could not publish $DMG"
# 替换版本文件和确认发布这两步之间不要触发回滚。
trap '' INT TERM
mv "$PLIST_TMP" "$PLIST"
PUBLISHED=1
trap 'exit 130' INT TERM
note "$APP"

# ---------------------------------------------------------------------------
# 8. 只保留最新 KEEP_DMGS 个版本包
# ---------------------------------------------------------------------------
step "retention (KEEP_DMGS=$KEEP_DMGS)"
if [ "$KEEP_DMGS" -gt 0 ] 2>/dev/null; then
  kept=1
  while IFS= read -r old; do
    [ -n "$old" ] && [ "$old" != "$DMG" ] || continue
    kept=$((kept + 1))
    if [ "$kept" -gt "$KEEP_DMGS" ]; then
      rm -f "$old"
      note "pruned: $(basename "$old")"
    fi
  done < <(ls -t "$DIST"/"$APP_NAME"-*.dmg 2>/dev/null \
             | grep -E "/$APP_NAME-[0-9]+\.[0-9]+\.[0-9]+\.dmg$" || true)
else
  note "disabled; all DMGs kept"
fi

# ---------------------------------------------------------------------------
# 9. 报告
# ---------------------------------------------------------------------------

SIZE_BYTES="$(stat -f%z "$DMG")"
SIZE_HUMAN="$(du -h "$DMG" | cut -f1 | tr -d ' ')"
SHA="$(shasum -a 256 "$DMG" | cut -d' ' -f1)"

echo
echo "Done: $DMG"
echo "      size:    $SIZE_HUMAN ($SIZE_BYTES bytes)"
echo "      sha256:  $SHA"
echo "      version: $NEW_SHORT (build $NEW_BUILD)"
echo "      app:     $APP"
echo
echo "将 Resources/Info.plist 随对应的功能或修复一起提交，然后为该提交打标签 v${NEW_SHORT}。"
if previous_tag="$(git describe --tags --abbrev=0 --match 'v[0-9]*' 2>/dev/null)"; then
  change="$(git log --no-merges -1 --format=%s --extended-regexp \
    --grep='^(feat|fix|perf)(\([^)]+\))?!?: .+' "$previous_tag..HEAD")"
  if [ -n "$change" ]; then
    printf '若单独提交版本更新，建议标题为 chore(release): %s（v%s）\n' "${change#*: }" "$NEW_SHORT"
  fi
fi
