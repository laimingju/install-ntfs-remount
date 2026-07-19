#!/bin/bash
set -Eeuo pipefail
VERSION="1.1.0"
LABEL="com.local.ntfs-remount"
RUNTIME_SCRIPT="/usr/local/sbin/ntfs-remount.sh"
PLIST_PATH="/Library/LaunchDaemons/${LABEL}.plist"
LOG_PATH="/var/log/ntfs-remount.log"
ACTION="${1:-install}"

info(){ printf '[INFO] %s\n' "$*"; }
ok(){ printf '[ OK ] %s\n' "$*"; }
warn(){ printf '[WARN] %s\n' "$*" >&2; }
die(){ printf '[FAIL] %s\n' "$*" >&2; exit 1; }
require_macos(){ [[ "$(uname -s)" == Darwin ]] || die "只能在 macOS 上运行。"; }
require_root(){ [[ ${EUID:-$(id -u)} -eq 0 ]] || die "请使用 sudo 运行。"; }
console_user(){ local u="${SUDO_USER:-}"; [[ -n "$u" && "$u" != root ]] || u="$(stat -f '%Su' /dev/console 2>/dev/null || true)"; [[ -n "$u" && "$u" != root ]] || die "无法确定登录用户。"; printf '%s' "$u"; }
run_as_user(){ local u="$1"; shift; sudo -H -u "$u" "$@"; }
find_brew(){ for p in /usr/local/bin/brew /opt/homebrew/bin/brew; do [[ -x "$p" ]] && { printf '%s' "$p"; return; }; done; command -v brew 2>/dev/null || true; }
find_ntfs3g(){ for p in /usr/local/bin/ntfs-3g /opt/homebrew/bin/ntfs-3g /usr/local/sbin/ntfs-3g /opt/homebrew/sbin/ntfs-3g; do [[ -x "$p" ]] && { printf '%s' "$p"; return; }; done; command -v ntfs-3g 2>/dev/null || true; }
macfuse_installed(){ pkgutil --pkgs 2>/dev/null | grep -Eqi '(^|[.])(macfuse|osxfuse)([.]|$)' || [[ -d /Library/Filesystems/macfuse.fs ]]; }
unload_daemon(){ launchctl bootout "system/$LABEL" >/dev/null 2>&1 || true; launchctl bootout system "$PLIST_PATH" >/dev/null 2>&1 || true; }

install_deps(){
  local u="$1" brew ntfs
  brew="$(find_brew)"
  if [[ -z "$brew" ]]; then
    warn "未检测到 Homebrew，开始自动安装。"
    NONINTERACTIVE=1 run_as_user "$u" /bin/bash -c '/bin/bash -c "$(curl -fsSL https://raw.githubusercontent.com/Homebrew/install/HEAD/install.sh)"'
    brew="$(find_brew)"
    [[ -n "$brew" ]] || die "Homebrew 安装失败。"
  fi
  BREW_BIN="$brew"; ok "Homebrew: $BREW_BIN"
  run_as_user "$u" env PATH="$(dirname "$BREW_BIN"):/usr/local/bin:/opt/homebrew/bin:/usr/bin:/bin" "$BREW_BIN" update || warn "brew update 失败，继续。"
  if ! macfuse_installed; then
    run_as_user "$u" "$BREW_BIN" install --cask macfuse
  fi
  macfuse_installed || warn "macFUSE 已安装但可能仍需在隐私与安全中批准并重启。"
  ntfs="$(find_ntfs3g)"
  if [[ -z "$ntfs" ]]; then
    run_as_user "$u" "$BREW_BIN" tap gromgit/fuse
    run_as_user "$u" "$BREW_BIN" install gromgit/fuse/ntfs-3g-mac
    ntfs="$(find_ntfs3g)"
  fi
  [[ -x "$ntfs" ]] || die "找不到 ntfs-3g。"
  NTFS3G_BIN="$ntfs"; ok "ntfs-3g: $NTFS3G_BIN"
}

write_runtime(){
  mkdir -p "$(dirname "$RUNTIME_SCRIPT")"
  cat > "$RUNTIME_SCRIPT" <<'RUNTIME'
#!/bin/bash
set -u
VERSION="1.1.0"
LOG_PATH="/var/log/ntfs-remount.log"
LOCK_DIR="/var/run/ntfs-remount.lock"
WAIT_SECONDS="${NTFS_REMOUNT_WAIT_SECONDS:-60}"
EXCLUDE_SYSTEM_VOLUME=true
MODE="${1:-run}"
NTFS3G_BIN="__NTFS3G_BIN__"
PATH="/usr/local/bin:/opt/homebrew/bin:/usr/bin:/bin:/usr/sbin:/sbin"
export PATH
log(){ printf '%s [%s] %s\n' "$(date '+%F %T')" "$1" "$2" | tee -a "$LOG_PATH"; }
cleanup(){ rmdir "$LOCK_DIR" >/dev/null 2>&1 || true; }
touch "$LOG_PATH" || exit 1
[[ -x "$NTFS3G_BIN" ]] || { log ERROR "找不到 ntfs-3g: $NTFS3G_BIN"; exit 1; }
plist_value(){ /usr/libexec/PlistBuddy -c "Print :$2" "$1" 2>/dev/null || true; }
bool(){ case "${1:-}" in true|TRUE|Yes|YES|1) printf true;; *) printf false;; esac; }
all_ids(){ /usr/libexec/PlistBuddy -c 'Print :AllDisks' "$1" 2>/dev/null | sed -E 's/^[[:space:]]+//' | grep -E '^disk[0-9]+(s[0-9]+)?$' | sort -u; }
mount_line(){ /sbin/mount | awk -v mp="$1" 'index($0," on " mp " (")>0{print;exit}'; }
is_fuse(){ mount_line "$1" | grep -Eqi '\((macfuse|fuse|fusefs|fusefs_ntfs)(,|[)])'; }
is_apple_ro_ntfs(){ local l; l="$(mount_line "$1")"; [[ -n "$l" ]] && printf '%s' "$l" | grep -Eqi '\(ntfs,' && printf '%s' "$l" | grep -Eqi 'read-only'; }
safe_name(){ printf '%s' "${1//,/_}"; }
find_child_case_insensitive(){
  local parent="$1" name="$2" child base lower_base lower_name
  [[ -d "$parent" ]] || return 1
  lower_name="$(printf '%s' "$name" | tr '[:upper:]' '[:lower:]')"
  for child in "$parent"/*; do
    [[ -d "$child" ]] || continue
    base="${child##*/}"
    lower_base="$(printf '%s' "$base" | tr '[:upper:]' '[:lower:]')"
    if [[ "$lower_base" == "$lower_name" ]]; then
      printf '%s\n' "$child"
      return 0
    fi
  done
  return 1
}
has_windows_system_layout(){
  local mp="$1" windows_dir system32_dir config_dir
  [[ -d "$mp" ]] || return 1
  windows_dir="$(find_child_case_insensitive "$mp" Windows)" || return 1
  system32_dir="$(find_child_case_insensitive "$windows_dir" System32)" || return 1
  config_dir="$(find_child_case_insensitive "$system32_dir" config)" || return 1
  [[ -d "$config_dir" ]]
}
is_windows_system_volume(){
  [[ "$EXCLUDE_SYSTEM_VOLUME" == true ]] || return 1
  has_windows_system_layout "$1"
}
log_windows_system_skip(){
  local dev="$1" mp="$2" dry="$3"
  log WARN "Detected Windows system volume, skipped."
  log WARN "device=$dev"
  log WARN "mount_point=$mp"
  log WARN "reason=Windows/System32/config exists"
  if [[ "$dry" == true ]]; then
    log TEST "SKIP"
    log TEST "Reason: detected Windows system volume"
  fi
}

scan(){
  local dry="$1" lp ip id fs mounted mp name dev writable found=0 eligible=0 success=0 failed=0 skipped=0
  lp="$(mktemp /tmp/ntfs-remount-list.XXXXXX)"
  diskutil list -plist > "$lp" 2>/dev/null || { rm -f "$lp"; log ERROR "diskutil list -plist 失败。"; return 1; }
  while IFS= read -r id; do
    ip="$(mktemp /tmp/ntfs-remount-info.XXXXXX)"
    diskutil info -plist "$id" > "$ip" 2>/dev/null || { rm -f "$ip"; continue; }
    fs="$(plist_value "$ip" FilesystemPersonality)"
    [[ "$fs" == NTFS ]] || { rm -f "$ip"; continue; }
    found=$((found+1))
    mounted="$(bool "$(plist_value "$ip" Mounted)")"
    mp="$(plist_value "$ip" MountPoint)"
    name="$(plist_value "$ip" VolumeName)"
    dev="$(plist_value "$ip" DeviceNode)"
    writable="$(bool "$(plist_value "$ip" Writable)")"
    rm -f "$ip"
    [[ -n "$dev" ]] || dev="/dev/$id"
    if [[ "$mounted" != true || -z "$mp" ]]; then log INFO "跳过 $dev：未挂载。"; skipped=$((skipped+1)); continue; fi
    if is_fuse "$mp"; then log INFO "跳过 $dev ($mp)：已经由 macFUSE/ntfs-3g 挂载。"; skipped=$((skipped+1)); continue; fi
    if ! is_apple_ro_ntfs "$mp"; then
      [[ "$writable" == true ]] && log INFO "跳过 $dev ($mp)：已经可写。" || log WARN "跳过 $dev ($mp)：不是可确认的 Apple 只读 NTFS。"
      skipped=$((skipped+1)); continue
    fi
    if is_windows_system_volume "$mp"; then
      log_windows_system_skip "$dev" "$mp" "$dry"
      skipped=$((skipped+1)); continue
    fi
    eligible=$((eligible+1)); [[ -n "$name" ]] || name="$(basename "$mp")"; name="$(safe_name "$name")"
    if [[ "$dry" == true ]]; then
      log TEST "WOULD REMOUNT"
      log TEST "device=$dev"
      log TEST "mount_point=$mp"
      continue
    fi
    log INFO "准备重挂载：$dev -> $mp"
    if ! diskutil unmount "$dev" >> "$LOG_PATH" 2>&1; then log ERROR "$dev 卸载失败，可能正在被占用。"; failed=$((failed+1)); continue; fi
    sleep 1; mkdir -p "$mp"; chown root:wheel "$mp" 2>/dev/null || true; chmod 755 "$mp" 2>/dev/null || true
    if "$NTFS3G_BIN" "$dev" "$mp" -o local -o allow_other -o auto_xattr -o auto_cache -o "volname=$name" >> "$LOG_PATH" 2>&1; then
      sleep 1
      if is_fuse "$mp"; then log SUCCESS "$dev 已挂载到 $mp。"; success=$((success+1)); else log ERROR "$dev 未检测到 macFUSE 挂载。"; failed=$((failed+1)); fi
    else
      log ERROR "$dev 挂载失败；可能是 Windows 休眠/快速启动、脏卷，或 macFUSE 未批准。"
      failed=$((failed+1)); diskutil mount "$dev" >> "$LOG_PATH" 2>&1 || true
    fi
  done < <(all_ids "$lp")
  rm -f "$lp"
  log INFO "扫描结果：NTFS=$found，可处理=$eligible，成功=$success，失败=$failed，跳过=$skipped。"
  [[ $failed -eq 0 ]]
}

diagnose_volumes(){
  local lp ip id fs mounted mp dev found=0 system_volume action
  printf 'EXCLUDE_SYSTEM_VOLUME: %s\n' "$EXCLUDE_SYSTEM_VOLUME"
  lp="$(mktemp /tmp/ntfs-remount-doctor.XXXXXX)"
  diskutil list -plist > "$lp" 2>/dev/null || { rm -f "$lp"; printf 'Windows system volume: unknown\nAction: unavailable (disk scan failed)\n'; return 1; }
  while IFS= read -r id; do
    ip="$(mktemp /tmp/ntfs-remount-doctor-info.XXXXXX)"
    diskutil info -plist "$id" > "$ip" 2>/dev/null || { rm -f "$ip"; continue; }
    fs="$(plist_value "$ip" FilesystemPersonality)"
    mounted="$(bool "$(plist_value "$ip" Mounted)")"
    mp="$(plist_value "$ip" MountPoint)"
    dev="$(plist_value "$ip" DeviceNode)"
    rm -f "$ip"
    [[ "$fs" == NTFS && "$mounted" == true && -n "$mp" ]] || continue
    is_fuse "$mp" && continue
    is_apple_ro_ntfs "$mp" || continue
    [[ -n "$dev" ]] || dev="/dev/$id"
    found=$((found+1))
    if has_windows_system_layout "$mp"; then system_volume=yes; else system_volume=no; fi
    if is_windows_system_volume "$mp"; then action=skipped; else action="remount candidate"; fi
    printf 'Device: %s\nMount point: %s\nWindows system volume: %s\nAction: %s\n' "$dev" "$mp" "$system_volume" "$action"
  done < <(all_ids "$lp")
  rm -f "$lp"
  if [[ $found -eq 0 ]]; then
    printf 'Windows system volume: no\nAction: none (no remount candidate found)\n'
  fi
}

case "$MODE" in
  test|--dry-run) log INFO "测试扫描开始。"; scan true ;;
  doctor) diagnose_volumes ;;
  run)
    trap cleanup EXIT INT TERM
    mkdir "$LOCK_DIR" 2>/dev/null || { log INFO "已有实例正在运行，退出。"; exit 0; }
    log INFO "启动；最多等待 ${WAIT_SECONDS} 秒。"
    elapsed=0
    while (( elapsed <= WAIT_SECONDS )); do
      lp="$(mktemp /tmp/ntfs-remount-wait.XXXXXX)"; candidate=0
      if diskutil list -plist > "$lp" 2>/dev/null; then
        while IFS= read -r id; do
          ip="$(mktemp /tmp/ntfs-remount-wait-info.XXXXXX)"
          if diskutil info -plist "$id" > "$ip" 2>/dev/null; then
            fs="$(plist_value "$ip" FilesystemPersonality)"; mp="$(plist_value "$ip" MountPoint)"; md="$(bool "$(plist_value "$ip" Mounted)")"
            if [[ "$fs" == NTFS && "$md" == true && -n "$mp" ]] && is_apple_ro_ntfs "$mp"; then candidate=1; rm -f "$ip"; break; fi
          fi
          rm -f "$ip"
        done < <(all_ids "$lp")
      fi
      rm -f "$lp"
      [[ $candidate -eq 1 ]] && { scan false; exit $?; }
      (( elapsed == WAIT_SECONDS )) && { log INFO "等待结束：没有需要接管的 Apple 只读 NTFS 卷。"; exit 0; }
      sleep 2; elapsed=$((elapsed+2))
    done
    ;;
  *) echo "Usage: $0 [run|test]" >&2; exit 2;;
esac
RUNTIME
  sed -i '' "s|__NTFS3G_BIN__|$NTFS3G_BIN|g" "$RUNTIME_SCRIPT"
  chown root:wheel "$RUNTIME_SCRIPT"; chmod 755 "$RUNTIME_SCRIPT"
}

write_plist(){
  cat > "$PLIST_PATH" <<EOF2
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "https://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>Label</key><string>$LABEL</string>
<key>ProgramArguments</key><array><string>$RUNTIME_SCRIPT</string><string>run</string></array>
<key>RunAtLoad</key><true/>
<key>ProcessType</key><string>Background</string>
<key>StandardOutPath</key><string>$LOG_PATH</string>
<key>StandardErrorPath</key><string>$LOG_PATH</string>
</dict></plist>
EOF2
  chown root:wheel "$PLIST_PATH"; chmod 644 "$PLIST_PATH"; plutil -lint "$PLIST_PATH" >/dev/null || die "plist 校验失败。"
}

install_tool(){
  require_macos; require_root; local u; u="$(console_user)"
  info "Installing ntfs-remount v${VERSION}; console user: ${u}"
  install_deps "$u"
  unload_daemon; rm -f "$PLIST_PATH" "$RUNTIME_SCRIPT"
  write_runtime; write_plist
  touch "$LOG_PATH"; chown root:wheel "$LOG_PATH"; chmod 640 "$LOG_PATH"
  launchctl bootstrap system "$PLIST_PATH" || die "LaunchDaemon 加载失败。"
  launchctl enable "system/$LABEL" >/dev/null 2>&1 || true
  launchctl kickstart -k "system/$LABEL" >/dev/null 2>&1 || true
  ok "安装完成。日志：$LOG_PATH"
  warn "首次安装 macFUSE 后，可能仍需在“系统设置 → 隐私与安全”批准并重启。"
  warn "Windows 快速启动/休眠状态会导致 ntfs-3g 拒绝写入；请先在 Windows 中彻底关机。"
}

doctor(){ require_macos; require_root; echo "ntfs-remount v${VERSION}"; echo "macOS: $(sw_vers -productVersion 2>/dev/null)"; echo "CPU: $(uname -m)"; echo "Homebrew: $(find_brew)"; echo "ntfs-3g: $(find_ntfs3g)"; macfuse_installed && echo "macFUSE: installed" || echo "macFUSE: missing"; [[ -x "$RUNTIME_SCRIPT" ]] && echo "Runtime: installed" || echo "Runtime: missing"; launchctl print "system/$LABEL" >/dev/null 2>&1 && echo "Daemon: loaded" || echo "Daemon: not loaded"; mount | grep -Ei '\((ntfs|macfuse|fuse|fusefs)' || true; [[ -x "$RUNTIME_SCRIPT" ]] && "$RUNTIME_SCRIPT" doctor; }
uninstall_tool(){ require_macos; require_root; unload_daemon; rm -f "$PLIST_PATH" "$RUNTIME_SCRIPT"; ok "已卸载服务；保留 Homebrew、macFUSE 和 ntfs-3g。"; }

case "$ACTION" in
  install|'') install_tool ;;
  doctor) doctor ;;
  test) require_root; [[ -x "$RUNTIME_SCRIPT" ]] || die "尚未安装。"; "$RUNTIME_SCRIPT" test ;;
  run) require_root; [[ -x "$RUNTIME_SCRIPT" ]] || die "尚未安装。"; "$RUNTIME_SCRIPT" run ;;
  logs) require_root; tail -200 "$LOG_PATH" ;;
  repair) install_tool ;;
  uninstall) uninstall_tool ;;
  help|-h|--help) printf '用法：sudo bash %s [install|doctor|test|run|logs|repair|uninstall]\n' "$0" ;;
  *) die "未知操作：$ACTION" ;;
esac
