#!/usr/bin/env bash
# Called after integration so the actual driver paths are available.
select_smoke_targets() {
  SMOKE_TARGETS=()
  if [[ "$ROOT_FLAVOR" != none ]]; then
    SMOKE_TARGETS+=("${KSU_DRIVER_DIR}/kernelsu/")
  fi
  if [[ "$ENABLE_SUSFS" == 1 ]]; then
    SMOKE_TARGETS+=(
      fs/susfs.o
      fs/exec.o
      fs/namespace.o
      fs/proc/task_mmu.o
      fs/stat.o
      kernel/reboot.o
    )
    if [[ "$ROOT_FLAVOR" == finasu ]]; then
      SMOKE_TARGETS+=(fs/open.o fs/read_write.o kernel/sys.o "${KSU_DRIVER_DIR}/input/input.o")
    fi
  fi
  if [[ "$ENABLE_NOMOUNT" == 1 ]]; then
    SMOKE_TARGETS+=("${NOMOUNT_FS_DIR}/nomount/nomount.o")
  fi
  if [[ "$ENABLE_ZEROMOUNT" == 1 ]]; then
    SMOKE_TARGETS+=(
      fs/zeromount.o
      fs/namei.o
      fs/readdir.o
      fs/d_path.o
      fs/statfs.o
      fs/xattr.o
      fs/proc/base.o
    )
  fi
}
