#!/usr/bin/env bash
# Output variables are consumed by the calling scripts.
# shellcheck disable=SC2034
# Map a normalized root type to its repository, ref and optional fixed revision.
root_source() {
  KSU_REPO=""
  KSU_REF=""
  KSU_COMMIT=""
  case "$1" in
    None) ;;
    Official-KernelSU)
      KSU_REPO="https://github.com/tiann/KernelSU.git"
      KSU_REF="main"
      ;;
    KernelSU-Next)
      KSU_REPO="https://github.com/KernelSU-Next/KernelSU-Next.git"
      KSU_REF="dev"
      ;;
    KernelSU-Next-with-susfs|KernelSU-Next-with-susfs-nomount|KernelSU-Next-with-susfs-zeromount)
      KSU_REPO="https://github.com/pershoot/KernelSU-Next.git"
      KSU_REF="dev-susfs"
      KSU_COMMIT="980cce072b9f62406de0779b30b9632e8e0fcd25"
      if [[ "$1" == *zeromount ]]; then
        KSU_COMMIT="83349468baf83112f7ed327d6f41ed443f443058"
      fi
      ;;
    KowSU)
      KSU_REPO="https://github.com/KOWX712/KernelSU.git"
      KSU_REF="master"
      ;;
    FinaSU|FinaSU-with-susfs|FinaSU-with-nomount|FinaSU-with-susfs-nomount)
      KSU_REPO="https://github.com/LyraVoid/FinaSU.git"
      KSU_REF="$FINASU_RELEASE"
      KSU_COMMIT="$FINASU_COMMIT"
      ;;
    SukiSU-Ultra-with-KPM|SukiSU-Ultra-with-susfs-KPM|SukiSU-Ultra-with-susfs-nomount-KPM|SukiSU-Ultra-with-susfs-zeromount-KPM)
      KSU_REPO="https://github.com/SukiSU-Nova/SukiSU-Nova.git"
      case "$1" in
        *zeromount*)
          # ZeroMount still targets the v2.3.0 VFS patch layout.
          KSU_REF="7fbbb1f12e2410b69c8ebf958be84f165b8d0c93"
          KSU_COMMIT="$KSU_REF"
          ;;
        *susfs*)
          KSU_REF="builtin-new"
          KSU_COMMIT="5a3ec4145059ed2c4f22c70a16a28a616e104c33"
          ;;
        *)
          KSU_REF="v3.0.0"
          KSU_COMMIT="c60f21b9e00e35e898f8d21e0612465b76b9beec"
          ;;
      esac
      ;;
    BakaSU*)
      KSU_REPO="https://github.com/Baka-SU/BakaSU.git"
      KSU_REF="main"
      if [[ "$1" == *susfs* ]]; then
        if [[ "$1" == *zeromount* ]]; then
          KSU_REF="fa8311f632a215b5381ec644627c6198d1e8a13e"
          KSU_COMMIT="$KSU_REF"
        else
          KSU_COMMIT="963810b7a14406599ced98b8d64107921b01a951"
        fi
      fi
      ;;
    *) echo "::error::Unknown root type $1" >&2; return 1 ;;
  esac
}

nomount_source() {
  NOMOUNT_REPO="https://github.com/maxsteeel/nomount.git"
  NOMOUNT_REF=""
  NOMOUNT_COMMIT=""
  if [[ "$1" == FinaSU*nomount* ]]; then
    NOMOUNT_REPO="$KSU_REPO"
    NOMOUNT_REF="$FINASU_RELEASE:userspace/nomount"
    NOMOUNT_COMMIT="$FINASU_COMMIT"
  elif [[ "$1" == *nomount* ]]; then
    NOMOUNT_REF="master"
  fi
}
