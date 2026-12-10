# Sourced by the bin/*-container wrappers: fc_main <image> <tool> [args...]
# runs <tool> of images/<image> in a container of its own and exits with its
# status.
#
# Environment:
#   FLASH_CONTAINERS_ENGINE          podman or docker (default: podman if
#                                    installed, else docker)
#   FLASH_CONTAINERS_ACCEPT_LICENSES yes: accept the runtimes' licences when
#                                    an image is built (else asked on a TTY)
#   FLASH_CONTAINERS_BUILD_ARGS      more arguments for the engine's build
#   FLASH_CONTAINERS_RUN_ARGS        more arguments for the engine's run, such
#                                    as --device /dev/dri
#   FLASH_CONTAINERS_IMAGE           an image to run in place of the one built
#                                    from images/<image>
#   FLASH_CONTAINERS_TIMEOUT         end the tool after that many seconds
#   FLASH_CONTAINERS_SCREEN          the virtual display, as Xvfb's -screen
#                                    (default 1920x1080x24)
#   FLASH_CONTAINERS_GPU             a render node, such as /dev/dri/renderD128:
#                                    draw on that GPU (Mesa's drivers) in place
#                                    of the CPU
#
# Wrapper flags, before the tool's arguments:
#   --build   build the image again, even if it exists
#   --shell   a shell in the container in place of the tool

FC_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"

fc_die() {
  echo "flash-containers: $*" >&2
  exit 125
}

fc_engine() {
  if [[ -n ${FLASH_CONTAINERS_ENGINE:-} ]]; then
    echo "$FLASH_CONTAINERS_ENGINE"
  elif command -v podman >/dev/null 2>&1; then
    echo podman
  elif command -v docker >/dev/null 2>&1; then
    echo docker
  else
    fc_die "neither podman nor docker is installed"
  fi
}

# The image an image builds FROM, if it is one of these: the name in its
# Containerfile's "ARG BASE=localhost/flash-containers-<name>".
fc_base_of() {
  sed -n 's|^ARG BASE=localhost/flash-containers-\([a-z0-9-]*\).*|\1|p' \
    "$FC_ROOT/images/$1/Containerfile"
}

# The image's tag follows its sources and its base's, so that a change to
# them builds it again on the next run.
fc_image_ref() {
  local image="$1"
  local dirs=("$image") base="$image" hash
  while base=$(fc_base_of "$base") && [[ -n $base ]]; do
    dirs+=("$base")
  done

  hash=$(cd "$FC_ROOT/images" && find "${dirs[@]}" common -type f -print0 | LC_ALL=C sort -z |
    xargs -0 sha256sum | sha256sum | cut -c1-12)
  echo "localhost/flash-containers-$image:$hash"
}

fc_image_exists() {
  local engine="$1" ref="$2"
  "$engine" image inspect "$ref" >/dev/null 2>&1
}

FC_ACCEPTED=0

fc_accept_licenses() {
  local image="$1"
  if ((FC_ACCEPTED)); then
    return 0
  fi

  case "${FLASH_CONTAINERS_ACCEPT_LICENSES:-}" in
    yes | YES | 1 | true)
      FC_ACCEPTED=1
      return 0
      ;;
  esac

  if [[ -r /dev/tty && -w /dev/tty ]] && { : </dev/tty; } 2>/dev/null; then
    {
      echo "flash-containers: building the $image image downloads a runtime under"
      echo "its owner's licence (see README.md, \"Licences\")."
    } >/dev/tty
    local answer
    read -r -p "Do you accept it? [y/N] " answer </dev/tty >/dev/tty 2>&1
    if [[ $answer == [yY]* ]]; then
      FC_ACCEPTED=1
      return 0
    fi
  fi

  fc_die "the $image image downloads a runtime under its owner's licence: set" \
    "FLASH_CONTAINERS_ACCEPT_LICENSES=yes to accept it (see README.md)"
}

# Builds an image, its base first if that is missing.
fc_build() {
  local engine="$1" image="$2" ref="$3"
  local base base_ref extra=()
  fc_accept_licenses "$image"
  base=$(fc_base_of "$image")
  if [[ -n $base ]]; then
    base_ref=$(fc_image_ref "$base")
    if ! fc_image_exists "$engine" "$base_ref"; then
      fc_build "$engine" "$base" "$base_ref"
    fi
    extra+=(--build-arg "BASE=$base_ref")
  fi

  echo "flash-containers: building $ref (once; it downloads its runtime)" >&2
  if [[ -n ${FLASH_CONTAINERS_BUILD_ARGS:-} ]]; then
    local more=()
    read -r -a more <<<"$FLASH_CONTAINERS_BUILD_ARGS"
    extra+=("${more[@]}")
  fi

  # The build's output on stderr: stdout is the tool's.
  "$engine" build -t "$ref" --build-arg ACCEPT_LICENSE=yes "${extra[@]}" \
    -f "$FC_ROOT/images/$image/Containerfile" "$FC_ROOT/images" >&2 ||
    fc_die "building $ref failed"
}

# Directories the container may not have the host's at the same path: its
# own system, and /tmp, where its X display and wineserver keep their sockets.
fc_reserved() {
  case "$1" in
    / | /tmp | /var/tmp | /bin | /boot | /dev | /etc | /lib | /lib64 | /opt | /proc | /root | /run | \
      /sbin | /sys | /usr | /var | /usr/* | /etc/* | /proc/* | /sys/* | /dev/* | /opt/* | /run/*)
      return 0
      ;;
  esac
  return 1
}

# The directory to mount for an absolute path an argument names: the path's,
# or the nearest existing one above it (an output not written yet).
fc_mount_dir() {
  local path="$1"
  if [[ -d $path ]]; then
    echo "$path"
    return
  fi

  path=$(dirname "$path")
  while [[ ! -d $path ]]; do
    path=$(dirname "$path")
  done
  echo "$path"
}

fc_main() {
  local image="$1" tool="$2"
  shift 2

  local rebuild=0 shell=0
  while (($#)); do
    case "$1" in
      --build) rebuild=1 ;;
      --shell) shell=1 ;;
      *) break ;;
    esac
    shift
  done

  local engine ref
  engine=$(fc_engine)
  if [[ -n ${FLASH_CONTAINERS_IMAGE:-} ]]; then
    ref="$FLASH_CONTAINERS_IMAGE"
  else
    ref=$(fc_image_ref "$image")
    if ((rebuild)) || ! fc_image_exists "$engine" "$ref"; then
      fc_build "$engine" "$image" "$ref"
    fi
  fi

  if ((rebuild && !shell && $# == 0)); then
    exit 0
  fi

  # The host's network, so that a runtime reaches servers on the host's
  # loopback (swf2es's oracle listens on 127.0.0.1); the current directory at
  # its own path, so that relative and absolute paths both resolve.
  local args=(run --rm --network host -e TZ="${TZ:-$(fc_host_zone)}")
  local work="$PWD"
  if fc_reserved "$work"; then
    work=/work
  fi
  args+=(-v "$PWD:$work" -w "$work")

  local mounts=() arg path dir parts=()
  if [[ $work == "$PWD" ]]; then
    mounts+=("$PWD")
  fi
  # Paths: an argument that is one, or the value after "=" in one, which may
  # be a list separated by commas (as -source-path=a,b).
  local paths=() value part
  for arg in "$@"; do
    if [[ $arg == /* ]]; then
      paths+=("$arg")
    elif [[ $arg == -*=* ]]; then
      value="${arg#*=}"
      IFS=, read -r -a parts <<<"$value"
      for part in "${parts[@]}"; do
        if [[ $part == /* ]]; then
          paths+=("$part")
        fi
      done
    fi
  done

  for path in "${paths[@]}"; do

    dir=$(fc_mount_dir "$path")
    if fc_reserved "$dir"; then
      if [[ -e $path && ! -d $path && $path != /proc/* && $path != /sys/* && $path != /dev/* ]]; then
        args+=(-v "$path:$path")
      fi
      continue
    fi

    local covered=0 m
    for m in "${mounts[@]}"; do
      if [[ $dir == "$m" || $dir == "$m"/* ]]; then
        covered=1
        break
      fi
    done
    if ((!covered)); then
      mounts+=("$dir")
      args+=(-v "$dir:$dir")
    fi
  done

  if [[ -d /sys/fs/selinux ]]; then
    # On SELinux hosts the container cannot read mounts labelled user_home_t;
    # relabelling them (:z) rewrites host labels, so label confinement is
    # turned off for this container instead.
    args+=(--security-opt label=disable)
  fi

  if "$engine" --version 2>/dev/null | grep -qi podman; then
    # Rootless Podman maps the container's root to the caller: files written
    # to mounts are the caller's.
    :
  elif "$engine" info --format '{{json .SecurityOptions}}' 2>/dev/null | grep -q 'name=rootless'; then
    # Rootless Docker: the same.
    :
  elif [[ $(id -u) != 0 ]]; then
    # Rootful Docker: the entrypoint runs the tool as the caller.
    args+=(-e "HOST_UID=$(id -u)" -e "HOST_GID=$(id -g)")
  fi

  local var
  for var in FLASH_CONTAINERS_TIMEOUT FLASH_CONTAINERS_SCREEN FLASH_CONTAINERS_CAPTURE \
    FLASH_CONTAINERS_VNC FLASH_CONTAINERS_DIALOGS; do
    if [[ -n ${!var:-} ]]; then
      args+=(-e "$var=${!var}")
    fi
  done

  if [[ -n ${FLASH_CONTAINERS_GPU:-} ]]; then
    [[ -c $FLASH_CONTAINERS_GPU ]] || fc_die "FLASH_CONTAINERS_GPU: $FLASH_CONTAINERS_GPU is not a device"
    args+=(--device "$FLASH_CONTAINERS_GPU" -e "FLASH_CONTAINERS_GPU=$FLASH_CONTAINERS_GPU")
  fi

  if [[ -n ${FLASH_CONTAINERS_RUN_ARGS:-} ]]; then
    local extra=()
    read -r -a extra <<<"$FLASH_CONTAINERS_RUN_ARGS"
    args+=("${extra[@]}")
  fi

  if ((shell)); then
    if [[ -t 0 && -t 1 ]]; then
      args+=(-it)
    fi
    exec "$engine" "${args[@]}" "$ref" shell "$@"
  fi

  # The container reads a pipe that only this script's sleep holds open, and
  # ends when it closes: when this script ends, or is killed with its process
  # group (as swf2es's oracle kills adl), which a killed engine client would
  # otherwise leave running.
  args+=(-i -e FLASH_CONTAINERS_STDIN_WATCH=1)
  local keeper child status=0
  exec 3< <(exec sleep 2147483647)
  keeper=$!
  "$engine" "${args[@]}" "$ref" "$tool" "$@" <&3 &
  child=$!
  exec 3<&-

  trap 'kill -TERM "$child" 2>/dev/null' TERM INT HUP
  while :; do
    status=0
    wait "$child" || status=$?
    # A trap interrupts wait with a status over 128; the child may live on.
    if ! kill -0 "$child" 2>/dev/null; then
      break
    fi
  done

  kill "$keeper" 2>/dev/null || true
  exit "$status"
}

# The host's time zone by name, which Wine takes the local time from as the
# host's own Wine does.
fc_host_zone() {
  local zone=""
  if [[ -L /etc/localtime ]]; then
    zone=$(readlink -f /etc/localtime)
    zone="${zone#*/zoneinfo/}"
  elif [[ -r /etc/timezone ]]; then
    zone=$(</etc/timezone)
  fi
  echo "${zone:-UTC}"
}
