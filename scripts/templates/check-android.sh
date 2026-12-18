#!/sbin/sh
# Called from the extracted AnyKernel directory after setup_env and device checks.
# Recovery's own getprop, vendor level and GKI generation can differ from the ROM.
target=$(awk '
  /^supported[.]versions=/ { count++; sub(/^[^=]*=/, ""); version=$0 }
  END { if (count != 1 || version !~ /^1[2-7]$/) exit 1; print version }
' anykernel.sh) || { echo "Missing or invalid Android package target."; exit 1; }

rom_properties() {
  if [ "$1" = true ]; then
    for key in ro.build.version.release ro.build.version.sdk ro.system.build.version.release ro.system.build.version.sdk; do
      value=$(getprop "$key" 2>/dev/null)
      [ -z "$value" ] || printf '%s=%s\n' "$key" "$value"
    done
  fi
  for file in /system/build.prop /system/etc/build.prop /system_root/system/build.prop /system/system/build.prop /system_root/build.prop; do
    if [ -r "$file" ]; then
      awk '/^ro[.](system[.])?build[.]version[.](release|sdk)=/ { print }' "$file" || return 1
    fi
  done
}

properties=$(rom_properties "$1") || { echo "Cannot read installed system properties."; exit 1; }
printf '%s\n' "$properties" | awk -v target="$target" '
  BEGIN {
    sdk[31]=12; sdk[32]=12; sdk[33]=13; sdk[34]=14
    sdk[35]=15; sdk[36]=16; sdk[37]=17
  }
  { sub(/\r$/, "") }
  /^ro\.(system\.)?build\.version\.release=/ {
    sub(/^[^=]*=/, "")
    if ($0 !~ /^1[2-7](\.[0-9]+)?(\.[0-9]+)?$/ && $0 != "12L") bad=1
    if (substr($0,1,2) != target) bad=1
    if ($0 == "12L" || $0 ~ /^12[.]1([.]|$)/) needs32=1
    release=$0
  }
  /^ro\.(system\.)?build\.version\.sdk=/ {
    sub(/^[^=]*=/, "")
    if ($0 !~ /^3[1-7]$/ || sdk[$0] != target || (api && api != $0)) bad=1
    api=$0
  }
  END {
    if (bad || !release || !api || (needs32 && api != 32)) {
      printf "Expected Android %s. ROM release=%s SDK=%s (missing, invalid or conflicting properties).\n", target, release, api
      exit 1
    }
    printf "Verified Android %s (SDK %s).\n", release, api
  }'
