#!/usr/bin/env bash
# Stops when a built file needs a library that a user's computer may not have.
set -euo pipefail
OUT=$1 bad=0
linux_ok='^(ld-linux-x86-64|libc|libm|libdl|librt|libpthread|libmvec|libgcc_s|libasound|libpulse|libva|libva-drm|libva-x11|libX11|libXext|libXfixes|libXrandr|libEGL)\.so\.[0-9]+$'
windows_ok='^(kernel32|user32|gdi32|advapi32|shell32|shlwapi|ole32|oleaut32|ntdll|bcrypt|bcryptprimitives|crypt32|secur32|ncrypt|ws2_32|winmm|version|imm32|dwmapi|uxtheme|avrt|opengl32|d3d9|d3d11|dxgi|dxva2|psapi|userenv|setupapi|cfgmgr32|rpcrt4|dwrite|shcore|pathcch|propsys|powrprof|iphlpapi|dbghelp|comctl32|comdlg32|api-ms-win-[a-z0-9-]+|ucrtbase)\.dll$'
for f in "$OUT"/*; do
  head -c 4 "$f" 2>/dev/null | grep -qaE '^(.ELF|MZ)' || continue
  case $f in
    *.dll | *.exe) needed=$(objdump -p "$f" | awk '/DLL Name:/ { print tolower($3) }') ok=$windows_ok ;;
    *) needed=$(objdump -p "$f" | awk '/NEEDED/ { print $2 }') ok=$linux_ok ;;
  esac
  echo "${f##*/} needs: $(sort -u <<<"$needed" | paste -sd' ' -)"
  # What is in the package itself is there.
  extra=$(grep -vE "$ok" <<<"$needed" | grep -vxF -f <(ls "$OUT") || true)
  [ -z "$extra" ] || { echo "  not on every computer: $(paste -sd' ' - <<<"$extra")" >&2; bad=1; }
done
exit $bad
