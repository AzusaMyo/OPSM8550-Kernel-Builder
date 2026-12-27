#!/usr/bin/env bash
# Resolve a reviewed ROM manifest locally, even after upstream rebases a branch.
# Called during planning and again when applying the plan to a build job.
# Populates the caller's source pins and installer device list.
# shellcheck disable=SC2034
resolve_rom_release() {
  local release="$1" device pair
  if [[ ! "$release" =~ ^crDroid-[0-9]+\.[0-9]+-[0-9]{8}-([a-z0-9]+)$ ]]; then
    echo "::error::Enter a ROM ID from scripts/config/rom-releases.json or two full lowercase SHAs (kernel first)." >&2
    return 1
  fi
  device="${BASH_REMATCH[1]}"
  pair="$(jq -er --arg id "$release" --arg profile "$PROFILE_ID" --arg branch "$KERNEL_BRANCH" '
    .[$id] // error("Unknown ROM release. Check scripts/config/rom-releases.json.")
    | if .profile != $profile then error("This ROM requires profile " + .profile)
      elif .branch != $branch then error("This ROM requires branch " + .branch)
      else [.kernel, .modules] | join(" ") end
  ' "$SCRIPT_DIR/config/rom-releases.json")" || return 1
  if [[ "$KERNEL_SOURCE" != crdroidandroid || " $DEVICE_CODENAMES " != *" $device "* ||
        ! "$pair" =~ ^[0-9a-f]{40}\ [0-9a-f]{40}$ ]]; then
    echo "::error::Invalid device or source pair for $release." >&2
    return 1
  fi

  # Limit the shared OnePlus 11 / 12R installer to the selected ROM's device.
  if [[ "$DEVICE_CODENAMES" != "$device" ]]; then
    DEVICE_NAMES="$(jq -er --arg profile "$PROFILE_ID" --arg device "$device" '
      .profiles[] | select(.profile_id == $profile) | .device_names_by_codename[$device] // error("Missing device IDs")
    ' "$PROFILES_JSON")" || return 1
    DEVICE_CODENAMES="$device"
  fi
  ROM_RELEASE="$release"
  read -r KERNEL_COMMIT MODULES_COMMIT <<< "$pair"
}
