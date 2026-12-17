#!/usr/bin/env bash
#
# KernelSU variant setup helpers. Sourced, not executed.
# Depends on lib/git-helpers.sh and lib/kernel-helpers.sh (insert_line_before_first_match,
# ensure_line_in_file, detect_kernelsu_driver_dir, kernelsu_kconfig_source_path).
#

_KSU_SETUP_LIB_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
if ! declare -F root_source >/dev/null 2>&1; then
  # shellcheck source=root-source.sh
  . "${_KSU_SETUP_LIB_DIR}/root-source.sh"
fi

setup_kernelsu_repo() {
  local owner="$1"
  local repo="$2"
  local requested_commit="$3"
  local repo_dir="$repo"
  local driver_dir
  local kconfig_source

  driver_dir="$(detect_kernelsu_driver_dir)" || {
    echo "::error::drivers directory not found in kernel tree"
    exit 1
  }
  kconfig_source="$(kernelsu_kconfig_source_path "$driver_dir")"

  git_checkout_pinned_commit \
    "https://github.com/${owner}/${repo}.git" \
    "$requested_commit" \
    "$repo_dir" \
    "${owner}/${repo}" || exit 1
  echo "[+] Cloned ${owner}/${repo} at ${requested_commit}."

  # Some vendor trees bundle KernelSU one level deeper. Replace its build
  # entries along with the source directory when installing an explicit preset.
  if [[ -f "$driver_dir/kernelsu/kernel/Kconfig" ]]; then
    if [[ "${PROFILE_ID:-}" == sm8450-oneplus10t-lineage ]] && \
       grep -Fq 'ksu_handle_stat(int *dfd, const char __user **filename_user' fs/stat.c; then
      local bundled_patch
      bundled_patch="${_KSU_SETUP_LIB_DIR}/../patches/ovaltine-replace-bundled-ksu.patch"
      git apply "$bundled_patch" || return 1
    fi
    sed -i -E "\|^[[:space:]]*source[[:space:]]+\"$driver_dir/kernelsu/kernel/Kconfig\"[[:space:]]*$|d" "$driver_dir/Kconfig"
    sed -i -E '\|^[[:space:]]*obj-\$\(CONFIG_KSU\)[[:space:]]*\+=[[:space:]]*kernelsu/kernel/?[[:space:]]*$|d' "$driver_dir/Makefile"
  fi
  rm -rf "$driver_dir/kernelsu"
  ln -sfn "$(realpath --relative-to="$driver_dir" "$repo_dir/kernel")" "$driver_dir/kernelsu"

  ensure_line_in_file "$driver_dir/Makefile" 'obj-$(CONFIG_KSU) += kernelsu/'
  insert_line_before_first_match "$driver_dir/Kconfig" "endmenu" "source \"$kconfig_source\""

  KSU_REPO_DIR="$(readlink -f "$repo_dir")"
  export KSU_REPO_DIR
  export KSU_KERNEL_DIR="${KSU_REPO_DIR}/kernel"
  export KSU_DRIVER_DIR="$driver_dir"
}

# Apply the chosen KSU preset from the commit resolved during profile setup.
install_ksu_variant() {
  local ksu_type="$1"
  local resolved_commit="${KSU_COMMIT:-}"
  local owner_repo owner repo

  root_source "$ksu_type" || exit 1
  if [[ "$ROOT_FLAVOR" == none ]]; then
    return 0
  fi

  KSU_COMMIT="$resolved_commit"
  : "${KSU_COMMIT:?KSU_COMMIT must be resolved for $ksu_type}"

  owner_repo="${KSU_REPO#https://github.com/}"
  owner_repo="${owner_repo%.git}"
  owner="${owner_repo%%/*}"
  repo="${owner_repo#*/}"
  if [[ -z "$owner" || -z "$repo" || "$owner" == "$owner_repo" ]]; then
    echo "::error::Unsupported KSU repository URL: $KSU_REPO"
    exit 1
  fi

  setup_kernelsu_repo "$owner" "$repo" "$KSU_COMMIT"
}
