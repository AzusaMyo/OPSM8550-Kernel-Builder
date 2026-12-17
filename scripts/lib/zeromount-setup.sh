#!/usr/bin/env bash
#
# ZeroMount VFS driver integration helpers. Sourced, not executed.
# Depends on lib/git-helpers.sh and an already-applied SUSFS integration.
#

# shellcheck source=pins.sh
. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/pins.sh"

zeromount_patch_sha256() {
  local gki_tag="$1"
  local digest="${ZEROMOUNT_PATCH_SHA256S[$gki_tag]:-}"

  if [[ -z "$digest" ]]; then
    echo "::error::No ZeroMount patch checksum is pinned for $gki_tag" >&2
    return 1
  fi
  printf '%s\n' "$digest"
}

repair_zeromount_stat_declaration() {
  local stat_file="${1:-fs/stat.c}"
  local positions
  local zeromount_guard_line
  local declaration_line
  local temp_file

  positions="$(awk '
    /^static int vfs_statx\(/ { in_vfs_statx = 1 }
    in_vfs_statx && !zeromount_guard && /^#ifdef CONFIG_ZEROMOUNT$/ {
      zeromount_guard = NR
    }
    in_vfs_statx && !declaration && /^[[:space:]]*struct filename \*fname = NULL;$/ {
      declaration = NR
    }
    END { print zeromount_guard, declaration }
  ' "$stat_file")"
  read -r zeromount_guard_line declaration_line <<< "$positions"

  if [[ -z "$zeromount_guard_line" ]]; then
    echo "::error::Could not locate the ZeroMount vfs_statx hook in $stat_file."
    return 1
  fi
  # Android 6.1 passes a struct filename into vfs_statx and has no local
  # SUSFS fname declaration to relocate.
  if [[ -z "$declaration_line" ]]; then
    return 0
  fi
  if (( declaration_line < zeromount_guard_line )); then
    return 0
  fi

  temp_file="$(mktemp "${stat_file}.zeromount.XXXXXX")"
  if ! awk '
    /^static int vfs_statx\(/ { in_vfs_statx = 1 }
    in_vfs_statx && !inserted && /^#ifdef CONFIG_KSU_SUSFS$/ {
      print
      print "\tstruct filename *fname = NULL;"
      inserted = 1
      next
    }
    in_vfs_statx && /^[[:space:]]*struct filename \*fname = NULL;$/ {
      removed++
      next
    }
    { print }
    END {
      if (inserted != 1 || removed != 1)
        exit 1
    }
  ' "$stat_file" > "$temp_file"; then
    rm -f "$temp_file"
    echo "::error::Failed to repair the ZeroMount declaration order in $stat_file."
    return 1
  fi
  chmod --reference="$stat_file" "$temp_file"
  mv "$temp_file" "$stat_file"
  echo "[+] Moved the ZeroMount/SUSFS vfs_statx declaration before executable code."
}

install_zeromount() {
  local repo="$1"
  local commit="$2"
  local gki_tag="$3"
  local repo_dir="ZeroMount-patches"
  local patch_file
  local expected_sha
  local actual_sha

  case "$gki_tag" in
    android13-5.10|android13-5.15|android14-5.15|android14-6.1) ;;
    *)
      echo "::error::Unsupported ZeroMount GKI target: $gki_tag"
      exit 1
      ;;
  esac

  git_checkout_pinned_commit "$repo" "$commit" "$repo_dir" "ZeroMount patches" || exit 1

  patch_file="${repo_dir}/${gki_tag}/SukiSU-Ultra/patches/60_zeromount-${gki_tag}.patch"
  test -s "$patch_file" || {
    echo "::error::ZeroMount patch is missing at $patch_file."
    exit 1
  }

  expected_sha="$(zeromount_patch_sha256 "$gki_tag")"
  actual_sha="$(sha256sum "$patch_file" | awk '{print $1}')"
  if [[ "$actual_sha" != "$expected_sha" ]]; then
    echo "::error::ZeroMount patch checksum mismatch for $gki_tag: expected $expected_sha, got $actual_sha."
    exit 1
  fi

  # Check the whole vendor-tree application before changing files so ordinary
  # context drift fails before the real patch pass starts.
  if ! patch --dry-run --batch --forward --fuzz=3 -p1 < "$patch_file"; then
    echo "::error::ZeroMount $gki_tag patch is incompatible with this kernel/SUSFS tree."
    exit 1
  fi
  patch --batch --forward --fuzz=3 -p1 < "$patch_file"

  # The pinned patches place SUSFS's fname declaration below the ZeroMount
  # hook. Android kernels build as GNU89 with declaration-after-statement
  # promoted to an error, so normalize that known combined-feature layout.
  repair_zeromount_stat_declaration fs/stat.c
  # On the 5.10 tree, ZeroMount can place the existing prototype below a
  # SUSFS caller when the vendor statfs layout differs from the patch base.
  local statfs_decl='extern int susfs_sus_kstat_spoof_vfs_statfs(struct inode *inode, struct kstatfs *buf, bool *is_fuse);'
  if [[ "$gki_tag" == android13-5.10 ]] && grep -Fxq "$statfs_decl" fs/statfs.c; then
    sed -i '/^extern int susfs_sus_kstat_spoof_vfs_statfs(/d' fs/statfs.c
    insert_line_before_first_match fs/statfs.c '#ifdef CONFIG_KSU_SUSFS_SUS_KSTAT' "$statfs_decl"
  fi

  if find . -type f -name '*.rej' -print -quit | grep -q .; then
    echo "::error::ZeroMount integration left patch reject files."
    find . -type f -name '*.rej' -print
    exit 1
  fi

  ZEROMOUNT_GKI_TAG="$gki_tag"
  ZEROMOUNT_PATCH_FILE="$patch_file"
  ZEROMOUNT_PATCH_SHA256="$actual_sha"
  export ZEROMOUNT_GKI_TAG ZEROMOUNT_PATCH_FILE ZEROMOUNT_PATCH_SHA256
  {
    echo "ZEROMOUNT_GKI_TAG=$ZEROMOUNT_GKI_TAG"
    echo "ZEROMOUNT_PATCH_FILE=$ZEROMOUNT_PATCH_FILE"
    echo "ZEROMOUNT_PATCH_SHA256=$ZEROMOUNT_PATCH_SHA256"
  } >> "$GITHUB_ENV"

  echo "[+] Integrated ZeroMount VFS driver for $gki_tag from $commit."
}
