#!/usr/bin/env bash
# NeuroSense X — environment checker.
# Prints what is available. Exits non-zero only if a core, currently-required
# tool is missing. SDKs are reported as informational (not hard failures) until
# their installation is approved.
set -u

printf 'NeuroSense X — environment check\n'
printf '=================================\n'
printf 'Date: %s\n' "$(date -u '+%Y-%m-%d %H:%M UTC')"
printf 'OS:   %s\n' "$(uname -srm)"
printf '\n'

status=0
check() {
  local label="$1" cmd="$2" required="$3"
  if command -v "$cmd" >/dev/null 2>&1; then
    local ver
    ver=$("$cmd" --version 2>&1 | head -n 1)
    printf '  [OK]      %-12s %s\n' "$label" "$ver"
  else
    if [ "$required" = "yes" ]; then
      printf '  [MISSING] %-12s REQUIRED\n' "$label"
      status=1
    else
      printf '  [OPTIONAL] %-11s not installed\n' "$label"
    fi
  fi
}

printf 'Core tools:\n'
check git   git   yes
check python python3 yes
check gcc   g++   yes
check cmake cmake yes
check make  make  no
check node  node  yes
check npm   npm   no

printf '\nOptional / later-phase tools:\n'
check flutter flutter no
check dart    dart   no
check java    java   no
check adb     adb    no
check ninja   ninja  no

printf '\nPython packages:\n'
python3 - <<'PY'
import importlib.util
for name in ("numpy", "pytest", "fastapi", "uvicorn", "sqlalchemy"):
    print(f"  {'[OK]     ' if importlib.util.find_spec(name) else '[MISSING]'} {name}")
PY

printf '\nDisk space:\n'
df -h . | tail -n 1 | sed 's/^/  /'

printf '\nAndroid environment variables:\n'
printf '  ANDROID_HOME=%s\n' "${ANDROID_HOME:-<unset>}"
printf '  ANDROID_SDK_ROOT=%s\n' "${ANDROID_SDK_ROOT:-<unset>}"

printf '\nResult: '
if [ "$status" -eq 0 ]; then
  printf 'all currently-required tools present.\n'
else
  printf 'a required tool is missing (see above).\n'
fi
exit "$status"
