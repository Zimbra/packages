#!/usr/bin/env bash
# Build the selected packages for this platform. Package build dependencies are
# read from package metadata or installed by the package Makefile.

set -euo pipefail

install_package_deps() {
  [ "$#" -gt 0 ] || return 0

  local output rc
  local -a install_cmd
  if command -v apt-get >/dev/null 2>&1; then
    install_cmd=(
      sudo env DEBIAN_FRONTEND=noninteractive
      apt-get -qq --assume-yes --no-install-recommends
      -o Dpkg::Use-Pty=0 install
    )
  elif command -v yum >/dev/null 2>&1; then
    install_cmd=(sudo yum -q -y install)
  else
    echo "ERROR: neither apt-get nor yum is available to install dependencies" >&2
    return 1
  fi

  if output="$("${install_cmd[@]}" "$@" 2>&1)"; then
    echo "${DEP_CONTEXT:-Dependencies} ready: $*"
    return 0
  else
    rc=$?
  fi

  echo "ERROR: failed to install dependencies: $*" >&2
  printf '%s\n' "$output" >&2
  return "$rc"
}

: "${PLATFORM_TAG:?PLATFORM_TAG must be set}"
INPUT="${1:-packages_to_build.txt}"
LOCAL_REPO="${LOCAL_REPO:-/tmp/local-pkg-repo}"

mkdir -p "build/dist_workspace/${PLATFORM_TAG}"

[ -s "$INPUT" ] || { echo "build: $INPUT is empty, nothing to build"; exit 0; }

manifest_field() {
  local file="$1" prefix="$2"
  awk -v prefix="$prefix" '
      $0 ~ "^"prefix":" { flag=1; sub("^"prefix":", ""); print; next }
      flag && /^[A-Za-z][A-Za-z0-9-]*:/ { flag=0 }
      flag { print }
    ' "$file"
}

filter_apt_output() {
  tr -d '\000' \
    | sed 's/\^@//g' \
    | grep -Ev "^$" \
    || true
}

apt_update() {
  local rc
  set +e
  sudo env DEBIAN_FRONTEND=noninteractive apt-get update -qq "$@" 2>&1 \
    | filter_apt_output
  rc="${PIPESTATUS[0]}"
  set -e
  return "$rc"
}

have_deb_build_tools() {
  command -v dpkg-buildpackage >/dev/null 2>&1 \
    && command -v dpkg-scanpackages >/dev/null 2>&1 \
    && command -v gcc >/dev/null 2>&1 \
    && command -v g++ >/dev/null 2>&1 \
    && command -v make >/dev/null 2>&1
}

have_rpm_build_tools() {
  command -v rpmbuild >/dev/null 2>&1 \
    && { command -v createrepo_c >/dev/null 2>&1 || command -v createrepo >/dev/null 2>&1; }
}

install_build_tooling() {
  if command -v apt-get >/dev/null 2>&1; then
    export DEBIAN_FRONTEND=noninteractive
    printf 'APT::Install-Recommends "false";\n' \
      | sudo tee /etc/apt/apt.conf.d/99-no-install-recommends >/dev/null
    apt_update

    if have_deb_build_tools; then
      echo "Build tools ready: dpkg-buildpackage, dpkg-scanpackages, gcc, g++, make"
      return 0
    fi

    local missing=()
    if ! command -v dpkg-buildpackage >/dev/null 2>&1 || ! command -v dpkg-scanpackages >/dev/null 2>&1; then
      missing+=("dpkg-dev")
    fi
    if ! command -v gcc >/dev/null 2>&1 || ! command -v g++ >/dev/null 2>&1 || ! command -v make >/dev/null 2>&1; then
      missing+=("build-essential")
    fi
    [ "${#missing[@]}" -eq 0 ] || install_package_deps "${missing[@]}"
  elif command -v yum >/dev/null 2>&1; then
    OS_VERSION=$(rpm -E %{rhel})
    if [ "$OS_VERSION" = "8" ]; then
      sudo sed -i \
        -e 's/^mirrorlist=/#mirrorlist=/' \
        -e 's/^metalink=/#metalink=/' \
        -e 's|^#baseurl=http://mirror.centos.org|baseurl=https://vault.centos.org|' \
        /etc/yum.repos.d/*.repo

      # Install dnf-plugins-core and enable powertools repository for CentOS 8 / Rocky 8
      echo "Installing dnf-plugins-core and enabling powertools repository..."
      sudo yum install -y dnf-plugins-core
      sudo yum config-manager --set-enabled powertools
    elif [ "$OS_VERSION" = "9" ]; then
      # Install dnf-plugins-core and enable crb repository for CentOS 9 / Rocky 9
      echo "Installing dnf-plugins-core and enabling crb repository..."
      sudo yum install -y dnf-plugins-core
      sudo yum config-manager --set-enabled crb
    fi

    if have_rpm_build_tools; then
      if command -v createrepo_c >/dev/null 2>&1; then
        echo "Build tools ready: rpmbuild, createrepo_c"
      else
        echo "Build tools ready: rpmbuild, createrepo"
      fi
      return 0
    fi

    local missing=()
    command -v rpmbuild >/dev/null 2>&1 || missing+=("rpm-build")
    if ! command -v createrepo_c >/dev/null 2>&1 && ! command -v createrepo >/dev/null 2>&1; then
      if ! sudo yum install -y --setopt=install_weak_deps=False "${missing[@]}" createrepo_c; then
        sudo yum install -y --setopt=install_weak_deps=False "${missing[@]}" createrepo
      fi
    elif [ "${#missing[@]}" -gt 0 ]; then
      sudo yum install -y --setopt=install_weak_deps=False "${missing[@]}"
    fi
  fi
}

# Check that internal build dependencies are available.
verify_build_deps() {
  local file="$1" prefix="$2"
  [ -f "$file" ] || { echo "verify-build-deps: $file not found, skipping"; return 0; }

  # Sibling packages from the same manifest are produced by the same build.
  local self_pkgs=""
  case "$file" in
    */debian/control)
      self_pkgs="$(grep -E '^Package:' "$file" | awk '{print $2}' | sort -u || true)"
      ;;
    *.spec)
      local base_name
      base_name="$(grep -E '^Name:' "$file" | head -1 | awk '{print $2}')"
      self_pkgs="$base_name"
      while IFS= read -r line; do
        local n
        case "$line" in
          *'-n '*) n="$(sed -E 's/.*-n[[:space:]]+([^[:space:]]+).*/\1/' <<<"$line")" ;;
          *)       n="${base_name}-$(awk '{print $2}' <<<"$line")" ;;
        esac
        [ -n "$n" ] && self_pkgs="$(printf '%s\n%s' "$self_pkgs" "$n")"
      done < <(grep -E '^%package' "$file" || true)
      ;;
  esac
  self_pkgs="$(printf '%s\n' "$self_pkgs" | sed '/^$/d' | sort -u)"
  is_self_produced() { [ -n "$self_pkgs" ] && grep -qxF "$1" <<<"$self_pkgs"; }

  local deps_with_versions
  deps_with_versions="$(manifest_field "$file" "$prefix" \
    | tr ',' '\n' \
    | sed -E 's/^[[:space:]]+//; s/[[:space:]]+$//' \
    | grep -E '^zimbra-' || true)"
  [ -z "$deps_with_versions" ] && return 0

  # deb/rpm version compare, preferring the platform-native comparator for
  # correct epoch/tilde semantics.
  version_ge() {
    local have="$1" want="$2"
    if command -v dpkg >/dev/null 2>&1; then
      dpkg --compare-versions "$have" ge "$want"
    elif command -v rpmdev-vercmp >/dev/null 2>&1; then
      rpmdev-vercmp "$have" "$want" >/dev/null 2>&1
      local rc=$?
      [ "$rc" = "0" ] || [ "$rc" = "11" ]
    else
      [ "$(printf '%s\n%s\n' "$want" "$have" | sort -V | tail -1)" = "$have" ]
    fi
  }
  installed_version() {
    local name="$1" s
    if command -v dpkg-query >/dev/null 2>&1; then
      s="$(dpkg-query -W -f='${Status} ${Version}' "$name" 2>/dev/null || true)"
      case "$s" in *"ok installed"*) echo "${s##* }" ;; esac
    elif command -v rpm >/dev/null 2>&1; then
      rpm -q "$name" >/dev/null 2>&1 && rpm -q --qf '%{VERSION}-%{RELEASE}' "$name" 2>/dev/null
    fi
  }
  # Newest published version. Do not parse "yum list" columns with a plain awk:
  # long repo ids make yum/dnf wrap the row onto two lines and the version is lost.
  published_version() {
    local name="$1"
    if command -v apt-cache >/dev/null 2>&1; then
      apt-cache madison "$name" 2>/dev/null | awk -F'|' 'NR==1{gsub(/ /,"",$2); print $2}'
    elif command -v dnf >/dev/null 2>&1; then
      { dnf -q repoquery --latest-limit=1 --qf '%{version}-%{release}' "$name" 2>/dev/null || true; } | head -1
    elif command -v yum >/dev/null 2>&1; then
      { yum -q --showduplicates list available "$name" 2>/dev/null || true; } \
        | awk -v n="$name" '
            NF==1 && index($1, n".")==1 { pend=1; next }
            pend { v=$1; pend=0; next }
            $1==n || index($1, n".")==1 { v=$2 }
            END { print v }'
    fi
  }

  local missing=0
  while IFS= read -r line; do
    [ -n "$line" ] || continue
    local name
    name=$(sed -E 's/[[:space:]]*\(.*//' <<<"$line" | sed -E 's/[[:space:]]*[<>=!].*//')

    if is_self_produced "$name"; then
      echo "verify-build-deps: SKIP  $name (sibling binary package produced by this same build)"
      continue
    fi

    local ver_raw=""
    case "$line" in
      *'('*) ver_raw=$(sed -E 's/.*\(>=?[[:space:]]*([^)]+)\).*/\1/' <<<"$line") ;;
      *)
        ver_raw=$(sed -E 's/^[^><=!]*[><=!]+[[:space:]]*//' <<<"$line")
        [ "$ver_raw" = "$line" ] && ver_raw=""
        ;;
    esac

    if [ -z "$ver_raw" ]; then
      local found_local=0
      if [ -d "$LOCAL_REPO" ]; then
        for f in "$LOCAL_REPO/${name}_"*.deb "$LOCAL_REPO/${name}-"*.rpm; do
          [ -e "$f" ] && { found_local=1; break; }
        done
      fi
      if [ "$found_local" = "1" ]; then
        echo "verify-build-deps: OK    $name (no version constraint, built earlier in this job)"
      elif [ -n "$(installed_version "$name")" ]; then
        echo "verify-build-deps: OK    $name (no version constraint, already installed in image)"
      elif [ -n "$(published_version "$name")" ]; then
        echo "verify-build-deps: OK    $name (no version constraint, published in configured repos)"
      else
        echo "verify-build-deps: MISSING  $name (no version constraint declared) - not built in this job, not installed, not published"
        missing=$((missing + 1))
      fi
      continue
    fi

    local ver_want="${ver_raw%%ZAPPEND*}"
    local found_local=0
    if [ -d "$LOCAL_REPO" ]; then
      for f in "$LOCAL_REPO/${name}_"*.deb "$LOCAL_REPO/${name}-"*.rpm; do
        [ -e "$f" ] || continue
        local base ver_have
        base="$(basename "$f")"
        ver_have="${base#${name}[-_]}"
        case "$base" in
          *.deb) ver_have="${ver_have%.deb}"; ver_have="${ver_have%_*}" ;;
          *.rpm) ver_have="${ver_have%.rpm}"; ver_have="${ver_have%.*}" ;;
        esac
        if version_ge "$ver_have" "$ver_want"; then
          found_local=1
          echo "verify-build-deps: OK   $name >= ${ver_want} (built earlier in this job, found ${ver_have})"
          break
        fi
      done
    fi
    [ "$found_local" = "1" ] && continue

    local ver_have
    ver_have="$(installed_version "$name")" || true
    if [ -n "$ver_have" ] && version_ge "$ver_have" "$ver_want"; then
      echo "verify-build-deps: OK   $name >= ${ver_want} (already installed in image, found ${ver_have})"
      continue
    fi

    ver_have="$(published_version "$name")" || true
    if [ -n "$ver_have" ] && version_ge "$ver_have" "$ver_want"; then
      echo "verify-build-deps: OK   $name >= ${ver_want} (published in configured repos, found ${ver_have})"
      continue
    fi

    echo "verify-build-deps: MISSING  $name >= ${ver_want} - not built in this job, not installed, not published"
    missing=$((missing + 1))
  done <<< "$deps_with_versions"

  if [ "$missing" -gt 0 ]; then
    echo ""
    echo "ERROR: $missing internal build-time dependency(ies) not resolvable."
    echo "Must be satisfiable one of 3 ways: built earlier in THIS job, already"
    echo "installed in the image, or published in the zimbra repo. None applied."
    exit 1
  fi
}

# Make built packages available to later builds in this job.
register_local_repo() {
  local pkg_build_dir="$1"
  mkdir -p "$LOCAL_REPO"

  local deb_files rpm_files
  deb_files=$(find "$pkg_build_dir" -name '*.deb' 2>/dev/null || true)
  rpm_files=$(find "$pkg_build_dir" -name '*.rpm' ! -name '*.src.rpm' 2>/dev/null || true)

  if [ -n "$deb_files" ] && command -v dpkg-scanpackages >/dev/null 2>&1; then
    cp $deb_files "$LOCAL_REPO/"
    ( cd "$LOCAL_REPO" && dpkg-scanpackages . /dev/null 2>/dev/null | gzip -9c > Packages.gz )
    if [ ! -f /etc/apt/sources.list.d/local-build.list ]; then
      echo "deb [trusted=yes] file:$LOCAL_REPO ./" | sudo tee /etc/apt/sources.list.d/local-build.list >/dev/null
      printf 'Package: *\nPin: origin ""\nPin-Priority: 1001\n' | sudo tee /etc/apt/preferences.d/local-build >/dev/null
    fi
    apt_update \
      -o Dir::Etc::sourcelist="sources.list.d/local-build.list" \
      -o Dir::Etc::sourceparts="-" \
      -o APT::Get::List-Cleanup="0"
    echo "register-local-repo: added $(wc -w <<<"$deb_files") deb(s) to $LOCAL_REPO"
  fi

  if [ -n "$rpm_files" ]; then
    local createrepo_bin=""
    if command -v createrepo_c >/dev/null 2>&1; then createrepo_bin="createrepo_c"
    elif command -v createrepo >/dev/null 2>&1; then createrepo_bin="createrepo"; fi
    if [ -n "$createrepo_bin" ]; then
      cp $rpm_files "$LOCAL_REPO/"
      "$createrepo_bin" --update "$LOCAL_REPO" >/dev/null
      if [ ! -f /etc/yum.repos.d/local-build.repo ]; then
        cat <<REPOEOF | sudo tee /etc/yum.repos.d/local-build.repo >/dev/null
[local-build]
name=local-build
baseurl=file://$LOCAL_REPO
enabled=1
gpgcheck=0
priority=1
REPOEOF
      fi
      sudo yum makecache -y --disablerepo="*" --enablerepo="local-build" >/dev/null 2>&1 || true
      echo "register-local-repo: added $(wc -w <<<"$rpm_files") rpm(s) to $LOCAL_REPO"
    else
      echo "register-local-repo: WARNING - neither createrepo_c nor createrepo found, skipping RPM registration" >&2
    fi
  fi
}

# Install external build dependencies from package metadata.
install_declared_build_deps() {
  local file="$1" prefix="$2" mode="${3:-strict}"
  local deps dep
  deps=$(manifest_field "$file" "$prefix" \
    | tr ',' '\n' \
    | sed -E 's/\(.*\)//; s/[<>=!].*//; s/^[[:space:]]+//; s/[[:space:]]+$//' \
    | grep -v '^$' \
    | grep -v '^zimbra-' \
    | sort -u || true)
  [ -n "$deps" ] || return 0
  if [ "$mode" = "lenient" ]; then
    # shellcheck disable=SC2086
    if DEP_CONTEXT="Build dependencies" install_package_deps $deps 2>/dev/null; then
      return 0
    fi
    for dep in $deps; do
      DEP_CONTEXT="Build dependency" install_package_deps "$dep" 2>/dev/null \
        || echo "handle_build_deps: WARNING - could not install external dependency '$dep', continuing"
    done
    return 0
  fi
  # shellcheck disable=SC2086
  DEP_CONTEXT="Build dependencies" install_package_deps $deps
}

# Avoid installing dependencies twice when the Makefile has a pkgadd target.
is_migrated_pkgadd() {
  local pkgpath="$1" target="$2" makefile="${pkgpath}/Makefile"
  [ -f "$makefile" ] && grep -qE "^${target}:" "$makefile"
}

handle_build_deps() {
  local pkgpath="$1" file field
  if command -v apt-get >/dev/null 2>&1; then
    file=$(find "$pkgpath" -path "*/debian/control" 2>/dev/null | head -1)
    field="Build-Depends"
    [ -n "$file" ] || return 0
    verify_build_deps "$file" "$field"
    if is_migrated_pkgadd "$pkgpath" "pkgadd_deb"; then
      echo "handle_build_deps: ${pkgpath}/Makefile handles internal zimbra deps via pkgadd; installing external metadata deps"
      install_declared_build_deps "$file" "$field" lenient
      return 0
    fi
    install_declared_build_deps "$file" "$field"
  elif command -v yum >/dev/null 2>&1; then
    file=$(find "$pkgpath" -path "*/SPECS/*.spec" 2>/dev/null | head -1)
    field="BuildRequires"
    [ -n "$file" ] || return 0
    verify_build_deps "$file" "$field"
    if is_migrated_pkgadd "$pkgpath" "pkgadd_rpm"; then
      echo "handle_build_deps: ${pkgpath}/Makefile handles internal zimbra deps via pkgadd; installing external metadata deps"
      install_declared_build_deps "$file" "$field" lenient
      return 0
    fi
    install_declared_build_deps "$file" "$field"
  fi
}

fmt_duration() {
  local t="$1"
  if [ "$t" -ge 60 ]; then
    printf '%dm %02ds' "$((t / 60))" "$((t % 60))"
  else
    printf '%ds' "$t"
  fi
}

# Build packages in the order provided by the input file.
install_build_tooling

export PKG_CONFIG_PATH="/opt/zimbra/common/lib/pkgconfig:${PKG_CONFIG_PATH:-}"
export PATH="${HOME}/.cargo/bin:${PATH}"

# Some packages do not build reliably with link-time optimization on newer Ubuntu.
if command -v apt-get >/dev/null 2>&1; then
  export DEB_BUILD_OPTIONS="${DEB_BUILD_OPTIONS:+$DEB_BUILD_OPTIONS }nolto"
  echo "Build setting: LTO disabled for Debian compatibility"
fi

total="$(grep -c . "$INPUT" || true)"
n=0
built=0
CURRENT_PKG=""
BUILD_START=$SECONDS

# One clear line at the very end of the log if anything fails.
on_exit() {
  local rc=$?
  if [ "$rc" -ne 0 ]; then
    echo ""
    echo "### BUILD FAILED (exit code ${rc}) while building: ${CURRENT_PKG:-setup} [${n}/${total}]"
  fi
}
trap on_exit EXIT

while IFS= read -r PKGPATH; do
  [ -n "$PKGPATH" ] || continue
  n=$((n + 1))
  CURRENT_PKG="$PKGPATH"
  PKG_START=$SECONDS

  echo ""
  echo "############################################################"
  echo "###  [${n}/${total}] Building ${PKGPATH}   (platform: ${PLATFORM_TAG})"
  echo "############################################################"

  if [ ! -d "$PKGPATH" ]; then
    echo "ERROR: $PKGPATH does not exist"
    exit 1
  fi

  PRE_HOOK="${PKGPATH}/ci/pre_build.sh"
  if [ -x "$PRE_HOOK" ]; then
    echo "--- [${n}/${total}] ${PKGPATH}: running pre-build hook ---"
    "$PRE_HOOK" "${PLATFORM_TAG}"
  fi

  handle_build_deps "$PKGPATH"

  echo "--- [${n}/${total}] ${PKGPATH}: make ---"
  ( cd "$PKGPATH" && make )

  register_local_repo "${PKGPATH}/build"

  find "${PKGPATH}/build" -type f \
    \( -name "*.deb" -o -name "*.rpm" \) ! -name "*.src.rpm" \
    -exec cp {} "build/dist_workspace/${PLATFORM_TAG}/" \;

  built=$((built + 1))
  echo "--- [${n}/${total}] ${PKGPATH}: done in $(fmt_duration $((SECONDS - PKG_START))) ---"
done < "$INPUT"

CURRENT_PKG=""
echo ""
echo "=== BUILD SUMMARY (${PLATFORM_TAG}): ${built}/${total} package(s) built in $(fmt_duration $((SECONDS - BUILD_START))) ==="
echo "=== build/dist_workspace/${PLATFORM_TAG} contents ==="
ls -la "build/dist_workspace/${PLATFORM_TAG}/"
