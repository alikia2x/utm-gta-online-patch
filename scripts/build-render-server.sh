#!/usr/bin/env bash
set -euo pipefail

# Rebuilds payload/QEMURenderServer (universal arm64 + x86_64) from
# utmapp/virglrenderer and patches/virglrenderer-reject-non-cross-adapter-row-major.patch.
#
# Requirements:
#   - macOS with Xcode or Command Line Tools
#   - meson, ninja, pkg-config, git
#   - Official UTM 5.0.9 installed at /Applications/UTM.app (or pass --utm <path>)

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"
PATCH_FILE="$REPO_ROOT/patches/virglrenderer-reject-non-cross-adapter-row-major.patch"
OUT_BIN="$REPO_ROOT/payload/QEMURenderServer"
OUT_SHA="$REPO_ROOT/payload/QEMURenderServer.sha256"

VIRGL_REPO="https://github.com/utmapp/virglrenderer.git"
VIRGL_COMMIT="dd0652b13e589c4c124ea79123a3adcd85173f4f"

EPOXY_REPO="https://github.com/utmapp/libepoxy.git"
EPOXY_COMMIT="bf98587477fe68d07b93319ece7b40a7d0e2eabe"

VULKAN_HEADERS_REPO="https://github.com/KhronosGroup/Vulkan-Headers.git"
VULKAN_HEADERS_COMMIT="d4a196d8c84e032d27f999adcea3075517c1c97f"

EGL_REGISTRY_REPO="https://github.com/KhronosGroup/EGL-Registry.git"
EGL_REGISTRY_COMMIT="aa39a34729e6d20b0b982e279c351976a5c91075"

UTM_APP="/Applications/UTM.app"
WORK_DIR=""
KEEP_WORK=0

usage() {
  cat <<EOF
Usage: $(basename "$0") [options]

Options:
  --utm <path>        Path to official UTM 5.0.9 app (default: /Applications/UTM.app)
  --work-dir <path>   Directory for temporary source checkouts and build artifacts
  --keep-work         Do not remove the temporary work directory on exit
  -h, --help          Show this help message
EOF
}

die() {
  printf '\nError: %s\n' "$*" >&2
  exit 1
}

info() {
  printf '==> %s\n' "$*"
}

while [ $# -gt 0 ]; do
  case "$1" in
    --utm)
      [ $# -ge 2 ] || die "--utm requires a path."
      UTM_APP="$2"
      shift 2
      ;;
    --work-dir)
      [ $# -ge 2 ] || die "--work-dir requires a path."
      WORK_DIR="$2"
      shift 2
      ;;
    --keep-work)
      KEEP_WORK=1
      shift
      ;;
    -h|--help)
      usage
      exit 0
      ;;
    *)
      die "Unknown option: $1 (run with --help for usage)"
      ;;
  esac
done

for cmd in git meson ninja pkg-config xcrun lipo strip install_name_tool otool shasum; do
  command -v "$cmd" >/dev/null 2>&1 || die "Required tool not found: $cmd"
done

[ -f "$PATCH_FILE" ] || die "Patch file not found: $PATCH_FILE"
[ -f "$UTM_APP/Contents/Frameworks/epoxy.0.framework/Versions/A/epoxy.0" ] || \
  die "Missing epoxy.0.framework inside $UTM_APP"
[ -f "$UTM_APP/Contents/Frameworks/vulkan.1.framework/Versions/A/vulkan.1" ] || \
  die "Missing vulkan.1.framework inside $UTM_APP"

SDK_PATH="$(xcrun --sdk macosx --show-sdk-path)"
PKG_CONFIG_BIN="$(command -v pkg-config)"

CREATED_TMP=0
if [ -z "$WORK_DIR" ]; then
  WORK_DIR="$(mktemp -d /tmp/utm-gta-build.XXXXXX)"
  CREATED_TMP=1
else
  mkdir -p "$WORK_DIR"
fi

cleanup() {
  if [ "$KEEP_WORK" -eq 0 ] && [ "$CREATED_TMP" -eq 1 ]; then
    rm -rf "$WORK_DIR"
  fi
}
trap cleanup EXIT

clone_pinned() {
  local name="$1"
  local url="$2"
  local commit="$3"
  local dest="$WORK_DIR/src/$name"
  if [ ! -d "$dest/.git" ]; then
    info "Fetching $name ($commit)..."
    mkdir -p "$dest"
    git -C "$dest" init -q
    git -C "$dest" remote add origin "$url"
    git -C "$dest" fetch --depth 1 origin "$commit"
    git -C "$dest" checkout -q FETCH_HEAD
  fi
}

mkdir -p "$WORK_DIR/src" "$WORK_DIR/sysroot/include" "$WORK_DIR/sysroot/lib/pkgconfig"

clone_pinned "virglrenderer" "$VIRGL_REPO" "$VIRGL_COMMIT"
clone_pinned "libepoxy" "$EPOXY_REPO" "$EPOXY_COMMIT"
clone_pinned "Vulkan-Headers" "$VULKAN_HEADERS_REPO" "$VULKAN_HEADERS_COMMIT"
clone_pinned "EGL-Registry" "$EGL_REGISTRY_REPO" "$EGL_REGISTRY_COMMIT"

info "Preparing minimal sysroot from $UTM_APP..."
cp "$UTM_APP/Contents/Frameworks/epoxy.0.framework/Versions/A/epoxy.0" \
  "$WORK_DIR/sysroot/lib/libepoxy.0.dylib"
ln -sf libepoxy.0.dylib "$WORK_DIR/sysroot/lib/libepoxy.dylib"

cp "$UTM_APP/Contents/Frameworks/vulkan.1.framework/Versions/A/vulkan.1" \
  "$WORK_DIR/sysroot/lib/libvulkan.1.dylib"
ln -sf libvulkan.1.dylib "$WORK_DIR/sysroot/lib/libvulkan.dylib"

cp -R "$WORK_DIR/src/Vulkan-Headers/include/vulkan" "$WORK_DIR/sysroot/include/"
cp -R "$WORK_DIR/src/Vulkan-Headers/include/vk_video" "$WORK_DIR/sysroot/include/"
cp -R "$WORK_DIR/src/EGL-Registry/api/EGL" "$WORK_DIR/sysroot/include/"
cp -R "$WORK_DIR/src/EGL-Registry/api/KHR" "$WORK_DIR/sysroot/include/"

info "Generating libepoxy headers..."
meson setup "$WORK_DIR/epoxy-build" "$WORK_DIR/src/libepoxy" \
  -Dprefix="$WORK_DIR/sysroot" \
  -Dtests=false -Dglx=no -Degl=yes -Ddocs=false -Dx11=false \
  --wipe >/dev/null
ninja -C "$WORK_DIR/epoxy-build" \
  include/epoxy/gl_generated.h \
  include/epoxy/gl_angle_ext_generated.h \
  include/epoxy/egl_generated.h \
  include/epoxy/egl_angle_ext_generated.h >/dev/null
mkdir -p "$WORK_DIR/sysroot/include/epoxy"
cp -R "$WORK_DIR/src/libepoxy/include/epoxy/"* "$WORK_DIR/sysroot/include/epoxy/"
cp "$WORK_DIR/epoxy-build/include/epoxy/"* "$WORK_DIR/sysroot/include/epoxy/"

cat > "$WORK_DIR/sysroot/lib/pkgconfig/epoxy.pc" <<EOF
prefix=$WORK_DIR/sysroot
libdir=\${prefix}/lib
includedir=\${prefix}/include

Name: epoxy
Description: GL dispatch library
Version: 1.5.9
Libs: -L\${libdir} -lepoxy.0
Cflags: -I\${includedir}
epoxy_has_glx=0
epoxy_has_egl=1
EOF

cat > "$WORK_DIR/sysroot/lib/pkgconfig/vulkan.pc" <<EOF
prefix=$WORK_DIR/sysroot
libdir=\${prefix}/lib
includedir=\${prefix}/include

Name: Vulkan-Loader
Description: Vulkan Loader
Version: 1.4.304
Libs: -L\${libdir} -lvulkan.1
Cflags: -I\${includedir}
EOF

info "Applying patch to virglrenderer..."
git -C "$WORK_DIR/src/virglrenderer" checkout -q -- .
git -C "$WORK_DIR/src/virglrenderer" apply "$PATCH_FILE"

export PKG_CONFIG_PATH="$WORK_DIR/sysroot/lib/pkgconfig"

build_arch() {
  local arch="$1"
  local cpu_family="$2"
  local cross_file="$WORK_DIR/cross-${arch}.ini"
  local build_dir="$WORK_DIR/virgl-build-${arch}"

  cat > "$cross_file" <<EOF
[properties]
needs_exe_wrapper = true
has_function_pipe2 = false
has_function_dup3 = false

[built-in options]
c_args = ['-arch', '${arch}', '-isysroot', '${SDK_PATH}', '-mmacosx-version-min=12.0', '-I${WORK_DIR}/sysroot/include']
cpp_args = ['-arch', '${arch}', '-isysroot', '${SDK_PATH}', '-mmacosx-version-min=12.0', '-I${WORK_DIR}/sysroot/include']
objc_args = ['-arch', '${arch}', '-isysroot', '${SDK_PATH}', '-mmacosx-version-min=12.0', '-I${WORK_DIR}/sysroot/include']
c_link_args = ['-arch', '${arch}', '-isysroot', '${SDK_PATH}', '-mmacosx-version-min=12.0', '-L${WORK_DIR}/sysroot/lib']
cpp_link_args = ['-arch', '${arch}', '-isysroot', '${SDK_PATH}', '-mmacosx-version-min=12.0', '-L${WORK_DIR}/sysroot/lib']
objc_link_args = ['-arch', '${arch}', '-isysroot', '${SDK_PATH}', '-mmacosx-version-min=12.0', '-L${WORK_DIR}/sysroot/lib']

[binaries]
c = 'clang'
cpp = 'clang++'
objc = 'clang'
ar = 'ar'
nm = 'nm'
pkgconfig = '${PKG_CONFIG_BIN}'
ranlib = 'ranlib'
strip = ['strip', '-x']

[host_machine]
system = 'darwin'
kernel = 'xnu'
subsystem = 'macos'
cpu_family = '${cpu_family}'
cpu = '${arch}'
endian = 'little'
EOF

  info "Building virgl_render_server (${arch})..."
  # Use a neutral prefix so no local build paths are embedded in the binary.
  meson setup "$build_dir" "$WORK_DIR/src/virglrenderer" \
    -Dbuildtype=release \
    -Dprefix=/usr/local \
    -Dtests=false \
    -Dcheck-gl-errors=false \
    -Dvenus=true \
    -Dneptune=true \
    -Dvulkan-dload=false \
    -Drender-server-mode=process \
    --cross-file="$cross_file" \
    --wipe >/dev/null

  ninja -C "$build_dir" server/virgl_render_server >/dev/null

  local dst="$WORK_DIR/QEMURenderServer.${arch}"
  cp "$build_dir/server/virgl_render_server" "$dst"
  chmod 755 "$dst"
  strip -x "$dst"

  local old_vk
  old_vk="$(otool -L "$dst" | awk '/vulkan/{print $1; exit}')"
  if [ -n "$old_vk" ] && [ "$old_vk" != "@rpath/vulkan.1.framework/Versions/A/vulkan.1" ]; then
    install_name_tool -change "$old_vk" "@rpath/vulkan.1.framework/Versions/A/vulkan.1" "$dst"
  fi

  local rp
  for rp in $(otool -l "$dst" | awk '/cmd LC_RPATH/{f=1;next} f&&/path /{print $2;f=0}'); do
    install_name_tool -delete_rpath "$rp" "$dst" || true
  done
  install_name_tool -add_rpath "@executable_path/../../../../../../../Frameworks" "$dst"
}

build_arch arm64 aarch64
build_arch x86_64 x86_64

mkdir -p "$(dirname "$OUT_BIN")"
info "Creating universal binary at $OUT_BIN..."
lipo -create "$WORK_DIR/QEMURenderServer.arm64" "$WORK_DIR/QEMURenderServer.x86_64" -output "$OUT_BIN"
chmod 755 "$OUT_BIN"

(cd "$(dirname "$OUT_BIN")" && shasum -a 256 "$(basename "$OUT_BIN")" > "$(basename "$OUT_SHA")")

info "Done. SHA-256:"
cat "$OUT_SHA"
