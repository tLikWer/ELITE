#!/usr/bin/env bash
set -euo pipefail

# Keep the selected Xcode/SDK. Never substitute an unrelated compiler or disable
# Metal targets just because Apple's optional-component catalog is unavailable.
elite_metal_probe_dir=$(mktemp -d "${TMPDIR:-/tmp}/elite-metal.XXXXXX")
cleanup() {
  rm -f -- "$elite_metal_probe_dir/probe.metal" "$elite_metal_probe_dir/probe.air" \
    "$elite_metal_probe_dir/probe.metallib" "$elite_metal_probe_dir/probe.log"
  rmdir -- "$elite_metal_probe_dir"
}
trap cleanup EXIT

cat > "$elite_metal_probe_dir/probe.metal" <<'METAL'
#include <metal_stdlib>
using namespace metal;
kernel void elite_probe(device float *values [[buffer(0)]], uint index [[thread_position_in_grid]]) {
    values[index] = float(index);
}
METAL

probe_metal() {
  # xcrun --find and metal -v can identify a launcher without proving compilation.
  # Remove old outputs so a failed retry cannot reuse a previous probe's artifacts.
  rm -f -- "$elite_metal_probe_dir/probe.air" "$elite_metal_probe_dir/probe.metallib"
  xcrun --sdk iphoneos metal -c "$elite_metal_probe_dir/probe.metal" \
    -o "$elite_metal_probe_dir/probe.air" || return 1
  test -s "$elite_metal_probe_dir/probe.air" || return 1
  xcrun --sdk iphoneos metallib "$elite_metal_probe_dir/probe.air" \
    -o "$elite_metal_probe_dir/probe.metallib" || return 1
  test -s "$elite_metal_probe_dir/probe.metallib"
}

if probe_metal > "$elite_metal_probe_dir/probe.log" 2>&1; then
  echo "PASS: installed Metal compiles and links for iphoneos; no component download needed"
  exit 0
fi
echo "Metal probe failed for the selected Xcode; attempting Apple's component installer" >&2
cat "$elite_metal_probe_dir/probe.log" >&2

for attempt in 1 2 3; do
  echo "MetalToolchain installation attempt $attempt/3"
  if xcodebuild -downloadComponent MetalToolchain; then
    echo "MetalToolchain installer completed; checking actual compiler and linker"
  else
    installer_status=$?
    echo "MetalToolchain installer failed (exit $installer_status); checking whether usable tools are present" >&2
  fi
  # The installer can change the selected tool's location. Clear xcrun's lookup cache.
  xcrun --kill-cache || true
  if probe_metal > "$elite_metal_probe_dir/probe.log" 2>&1; then
    echo "PASS: Metal compiles and links for iphoneos after installation attempt $attempt"
    exit 0
  fi
  cat "$elite_metal_probe_dir/probe.log" >&2
  if [ "$attempt" -lt 3 ]; then
    sleep "$((attempt * 15))"
  fi
done

echo "ERROR: selected Xcode still cannot compile/link iOS Metal after 3 installation attempts." >&2
echo "Check the Apple MetalToolchain catalog and the Codemagic image; the app build has not started." >&2
exit 70
