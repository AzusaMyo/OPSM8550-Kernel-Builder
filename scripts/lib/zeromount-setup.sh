#!/usr/bin/env bash
#
# ZeroMount VFS driver integration helpers. Sourced, not executed.
# Depends on lib/git-helpers.sh and an already-applied SUSFS integration.
#

zeromount_patch_sha256() {
  case "$1" in
    android13-5.10) echo "8c732bed88c2a4edb705aed8d4078f082c864003f5768cb1e89e4e34ac2a30ad" ;;
    android13-5.15) echo "ff80cb950813c1e763cb588eb2d88ed9fcb6abccb6238dc50be1072b89f65d77" ;;
    android14-5.15) echo "0eb3fb10de60dfad83f8304b531eaf52649322043782e9fcdcacf5fc46419179" ;;
    android14-6.1)  echo "5ee951743cfff33951b6b9ceef3dd8f97d34610311c689bf32095bdec2023e72" ;;
    *)
      echo "::error::No ZeroMount patch checksum is pinned for $1" >&2
      return 1
      ;;
  esac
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

  rm -rf "$repo_dir"
  git init -q "$repo_dir"
  git -C "$repo_dir" remote add origin "$repo"
  git_fetch_retry "$repo_dir" --depth=1 --no-tags origin "$commit"
  git -C "$repo_dir" checkout -q --detach FETCH_HEAD
  test "$(git -C "$repo_dir" rev-parse HEAD)" = "$commit" || {
    echo "::error::ZeroMount patch checkout does not match resolved commit $commit."
    exit 1
  }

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
