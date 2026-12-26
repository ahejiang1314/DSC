#!/usr/bin/env bash
# NetSec Toolkit Pro - Termux / Kali NetHunter / Debian
# Local-network reconnaissance and read-only host audit panel.
set -uo pipefail

APP_NAME="NetSec Toolkit Pro"
VERSION="3.0.0"
SCRIPT_PATH="$(readlink -f "$0" 2>/dev/null || printf '%s' "$0")"
SCRIPT_DIR="$(cd "$(dirname "$SCRIPT_PATH")" 2>/dev/null && pwd)"
CONFIG_DIR="${XDG_CONFIG_HOME:-$HOME/.config}/netsec-toolkit-pro"
mkdir -p "$CONFIG_DIR" 2>/dev/null || true
TARGET_FILE="$CONFIG_DIR/target.conf"
PROXY_FILE="$CONFIG_DIR/proxy.conf"
OUT_FILE="$CONFIG_DIR/output.conf"

if [[ -d /storage/emulated/0 && -w /storage/emulated/0 ]]; then
  DEFAULT_OUT="/storage/emulated/0/NetSecToolkitPro/output"
else
  DEFAULT_OUT="$HOME/NetSecToolkitPro/output"
fi

read_one_line() { [[ -f "$1" ]] && IFS= read -r REPLY < "$1" || REPLY=""; }
read_one_line "$TARGET_FILE"; TARGET="${REPLY:-192.168.1.100}"
read_one_line "$PROXY_FILE"; PROXY_ENDPOINT="${REPLY:-}"
read_one_line "$OUT_FILE"; OUT_BASE="${REPLY:-$DEFAULT_OUT}"

log_msg() { printf '[%s] %s\n' "$(date '+%H:%M:%S')" "$*"; }
have() { command -v "$1" >/dev/null 2>&1; }
run_limited() { local seconds="$1"; shift; if have timeout; then timeout "$seconds" "$@"; else "$@"; fi; }

is_ipv4() {
  local ip="$1" a b c d part
  [[ "$ip" =~ ^[0-9]{1,3}(\.[0-9]{1,3}){3}$ ]] || return 1
  IFS=. read -r a b c d <<< "$ip"
  for part in "$a" "$b" "$c" "$d"; do
    (( 10#$part <= 255 )) || return 1
  done
}

is_private_target() {
  local ip="$1" a b c d
  is_ipv4 "$ip" || return 1
  IFS=. read -r a b c d <<< "$ip"
  a=$((10#$a)); b=$((10#$b))
  # Deliberately restrict scans to loopback, RFC1918 LAN and link-local IPv4.
  (( a == 10 || a == 127 || (a == 172 && b >= 16 && b <= 31) || (a == 192 && b == 168) || (a == 169 && b == 254) ))
}

ENV_NAME="Linux"
if [[ -n "${TERMUX_VERSION:-}" || "${PREFIX:-}" == *com.termux* ]]; then
  ENV_NAME="Termux 原生"
elif [[ -r /etc/os-release ]] && grep -qiE '^(ID|NAME|PRETTY_NAME)=.*kali' /etc/os-release; then
  ENV_NAME="Kali NetHunter / Kali"
elif [[ -r /etc/os-release ]] && grep -qi 'debian' /etc/os-release; then
  ENV_NAME="Debian 系 Linux"
fi

ROOT_STATUS="普通用户"
CONTAINER_ROOT="否"
if [[ "$(id -u 2>/dev/null || echo 1)" == "0" ]]; then
  CONTAINER_ROOT="是（当前 shell UID 0）"
  ROOT_STATUS="容器/当前环境 UID 0"
fi
if [[ "$ENV_NAME" == "Termux 原生" ]]; then
  if have su; then
    SU_RESULT="$(timeout 2 su -c 'id -u' </dev/null 2>/dev/null | tail -n 1 || true)"
    if [[ "$SU_RESULT" == "0" ]]; then ROOT_STATUS="Android Root 可用（su 已授权）"; else ROOT_STATUS="未确认 Android Root（检测到 su，但未获授权/不可用）"; fi
  else
    ROOT_STATUS="未检测到 su；Termux 非 Root"
  fi
elif [[ "$ENV_NAME" == "Kali NetHunter / Kali" && "$CONTAINER_ROOT" != "否" ]]; then
  ROOT_STATUS="Kali 环境内 UID 0（不代表 Android 真 Root）"
fi

refresh_proxy() {
  local host port f val
  if [[ -n "$PROXY_ENDPOINT" ]]; then
    host="${PROXY_ENDPOINT%:*}"; port="${PROXY_ENDPOINT##*:}"
  else
    for f in "$HOME/socks_port" /storage/emulated/0/socks_port /sdcard/socks_port; do
      if [[ -s "$f" ]]; then
        val="$(tr -cd '0-9' < "$f" 2>/dev/null | head -c 5)"
        if [[ "$val" =~ ^[0-9]+$ ]] && (( 10#$val > 0 && 10#$val <= 65535 )); then
          PROXY_ENDPOINT="127.0.0.1:$val"; host=127.0.0.1; port="$val"; break
        fi
      fi
    done
  fi
  PROXY_STATUS="未配置"
  if [[ -n "$PROXY_ENDPOINT" ]]; then
    host="${PROXY_ENDPOINT%:*}"; port="${PROXY_ENDPOINT##*:}"
    if [[ "$host" == "127.0.0.1" && "$port" =~ ^[0-9]+$ ]] && (( 10#$port > 0 && 10#$port <= 65535 )); then
      if (echo >"/dev/tcp/127.0.0.1/$port") >/dev/null 2>&1; then PROXY_STATUS="SOCKS5 本机监听 127.0.0.1:$port"; else PROXY_STATUS="已配置 127.0.0.1:$port（未监听）"; fi
    else
      PROXY_STATUS="配置无效（仅显示本机代理，不支持远程跳板）"; fi
  fi
}

ensure_output() {
  mkdir -p "$OUT_BASE" 2>/dev/null || {
    OUT_BASE="$HOME/NetSecToolkitPro/output"; mkdir -p "$OUT_BASE" || return 1
    printf '%s\n' "$OUT_BASE" > "$OUT_FILE"
  }
}

run_as_root() {
  if [[ "$(id -u 2>/dev/null || echo 1)" == "0" ]]; then "$@"
  elif have sudo; then sudo "$@"
  else
    log_msg "当前没有安装权限：请在 Kali 中使用 root shell，或配置 sudo。"
    return 1
  fi
}

install_missing() {
  log_msg "检查并安装基础依赖……"
  if [[ "$ENV_NAME" == "Termux 原生" ]]; then
    if ! have pkg; then log_msg "未找到 pkg 包管理器。"; return 1; fi
    run_limited 120 pkg update -y || true
    local missing=() p
    for p in nmap curl openssl dig; do
      case "$p" in
        dig) have dig || missing+=(dnsutils) ;;
        *) have "$p" || missing+=("$p") ;;
      esac
    done
    ((${#missing[@]})) && run_limited 300 pkg install -y "${missing[@]}" || true
  elif have apt-get; then
    run_limited 180 run_as_root apt-get update || return 1
    local missing=() p
    have nmap || missing+=(nmap)
    have curl || missing+=(curl)
    have openssl || missing+=(openssl)
    have dig || missing+=(dnsutils)
    have ss || missing+=(iproute2)
    have ps || missing+=(procps)
    ((${#missing[@]})) && run_limited 300 run_as_root apt-get install -y "${missing[@]}" || true
  else
    log_msg "暂不支持自动安装此发行版；请手动安装 nmap curl openssl dnsutils。"
    return 1
  fi
  log_msg "依赖检查完成。缺失项会在【工具自检】中显示。"
}

update_packages() {
  log_msg "开始更新系统软件包……"
  if [[ "$ENV_NAME" == "Termux 原生" ]] && have pkg; then
    run_limited 180 pkg update -y && run_limited 600 pkg upgrade -y
  elif have apt-get; then
    run_limited 180 run_as_root apt-get update && run_limited 600 run_as_root apt-get upgrade -y
  else
    log_msg "未识别可用的更新管理器。"; return 1
  fi
  if [[ -d "$SCRIPT_DIR/.git" ]] && have git; then
    log_msg "检测到 Git 工作区，尝试快进更新工具脚本……"
    git -C "$SCRIPT_DIR" pull --ff-only || log_msg "脚本更新未完成；保留当前版本。"
  else
    log_msg "当前是单文件部署：系统依赖已更新；脚本自身更新需从项目 Git 仓库部署后使用。"
  fi
}

new_run_dir() {
  local ts; ts="$(date +%Y%m%d_%H%M%S)"
  RUN_DIR="$OUT_BASE/$ts"
  mkdir -p "$RUN_DIR" || return 1
  printf '%s\n' "$RUN_DIR" > "$OUT_BASE/latest_run.txt"
  : > "$RUN_DIR/run.log"
}

record_target() { printf '%s\n' "$TARGET" > "$TARGET_FILE"; }

show_banner() {
  refresh_proxy
  clear 2>/dev/null || true
  printf '┌──────────────────────────────────────────────────────────────┐\n'
  printf '│  %-60s│\n' "$APP_NAME v$VERSION"
  printf '│  %-60s│\n' "环境: $ENV_NAME"
  printf '│  %-60s│\n' "靶机: $TARGET"
  printf '│  %-60s│\n' "代理状态: $PROXY_STATUS"
  printf '│  %-60s│\n' "权限: $ROOT_STATUS"
  printf '│  %-60s│\n' "时间: $(date '+%F %T')"
  printf '│  %-60s│\n' "输出: $OUT_BASE"
  printf '└──────────────────────────────────────────────────────────────┘\n'
  cat <<'MENU'

【网络侦察｜仅私有局域网 IPv4】
 1) Nmap 常用端口与服务识别
 2) Nmap 全 TCP 端口检查
 3) DNS / 反向解析信息

【Web / TLS 安全检查】
 4) HTTP 响应头与服务器信息
 5) HTTPS 证书检查（443）
 6) robots.txt / sitemap.xml 检查

【本机防御审计】
 7) 进程、监听端口与路由审计
 8) 用户权限与启动项只读检查

【管理中心】
 9) 自动安装缺失依赖
10) 更新系统依赖 / Git 脚本
11) 工具自检
12) 修改靶机 IP
13) 设置本机 SOCKS5 状态显示
14) 修改输出目录
15) 查看最近一次报告位置
 0) 退出面板

注意：仅对你拥有或明确获准测试的私有局域网设备运行。
MENU
}

check_target() {
  if ! is_private_target "$TARGET"; then
    log_msg "目标不符合限制：仅接受 RFC1918 私有 IPv4、127.0.0.1 或 169.254/16。"
    return 1
  fi
}

scan_nmap() {
  check_target || return
  have nmap || { log_msg "缺少 nmap，请先运行选项 9。"; return 1; }
  new_run_dir || return
  log_msg "开始常用端口检查：$TARGET"
  nmap -sT -Pn -T3 --top-ports 100 --max-retries 1 --reason -sV --version-light "$TARGET" 2>&1 | tee "$RUN_DIR/nmap_common.txt" | tee -a "$RUN_DIR/run.log"
  printf '目标: %s\n时间: %s\n模式: 常用 TCP 端口与轻量服务识别\n' "$TARGET" "$(date '+%F %T')" > "$RUN_DIR/summary.txt"
  log_msg "结果保存：$RUN_DIR/nmap_common.txt"
}

scan_full() {
  check_target || return
  have nmap || { log_msg "缺少 nmap，请先运行选项 9。"; return 1; }
  new_run_dir || return
  log_msg "开始全 TCP 端口检查（可能需要较长时间）：$TARGET"
  nmap -sT -Pn -T3 -p- --max-retries 1 --reason "$TARGET" 2>&1 | tee "$RUN_DIR/nmap_full_tcp.txt" | tee -a "$RUN_DIR/run.log"
  printf '目标: %s\n时间: %s\n模式: 全 TCP 端口连通性检查\n' "$TARGET" "$(date '+%F %T')" > "$RUN_DIR/summary.txt"
  log_msg "结果保存：$RUN_DIR/nmap_full_tcp.txt"
}

dns_check() {
  check_target || return
  new_run_dir || return
  {
    echo "目标: $TARGET"; echo "时间: $(date '+%F %T')"; echo
    echo "== 反向解析 =="
    if have dig; then dig +time=2 +tries=1 -x "$TARGET"; elif have host; then host "$TARGET"; elif have getent; then getent hosts "$TARGET" || true; else echo "缺少 dig/host/getent"; fi
    echo; echo "== 路由与接口摘要 =="
    have ip && { ip route get "$TARGET" 2>&1; } || true
  } 2>&1 | tee "$RUN_DIR/dns.txt"
  log_msg "结果保存：$RUN_DIR/dns.txt"
}

web_headers() {
  check_target || return
  have curl || { log_msg "缺少 curl，请先运行选项 9。"; return 1; }
  new_run_dir || return
  local scheme port
  read -r -p "协议 http/https [http]: " scheme; scheme="${scheme:-http}"
  [[ "$scheme" == http || "$scheme" == https ]] || { log_msg "协议输入无效。"; return 1; }
  read -r -p "端口 [$( [[ "$scheme" == https ]] && echo 443 || echo 80 )]: " port
  if [[ -z "$port" ]]; then [[ "$scheme" == https ]] && port=443 || port=80; fi
  [[ "$port" =~ ^[0-9]+$ ]] && ((10#$port >= 1 && 10#$port <= 65535)) || { log_msg "端口无效。"; return 1; }
  log_msg "读取 $scheme://$TARGET:$port 的 HTTP 响应头……"
  curl -sS -I --connect-timeout 4 --max-time 10 "$scheme://$TARGET:$port/" 2>&1 | tee "$RUN_DIR/http_headers.txt"
  log_msg "结果保存：$RUN_DIR/http_headers.txt"
}

tls_check() {
  check_target || return
  have openssl || { log_msg "缺少 openssl，请先运行选项 9。"; return 1; }
  new_run_dir || return
  log_msg "读取 $TARGET:443 TLS 证书……"
  timeout 12 openssl s_client -connect "$TARGET:443" -servername "$TARGET" </dev/null 2>/dev/null \
    | openssl x509 -noout -subject -issuer -dates -fingerprint -sha256 2>&1 \
    | tee "$RUN_DIR/tls_certificate.txt"
  log_msg "结果保存：$RUN_DIR/tls_certificate.txt"
}

web_public_files() {
  check_target || return
  have curl || { log_msg "缺少 curl，请先运行选项 9。"; return 1; }
  new_run_dir || return
  local scheme port base item
  read -r -p "协议 http/https [http]: " scheme; scheme="${scheme:-http}"
  [[ "$scheme" == http || "$scheme" == https ]] || { log_msg "协议输入无效。"; return 1; }
  read -r -p "端口 [$( [[ "$scheme" == https ]] && echo 443 || echo 80 )]: " port
  if [[ -z "$port" ]]; then [[ "$scheme" == https ]] && port=443 || port=80; fi
  [[ "$port" =~ ^[0-9]+$ ]] && ((10#$port >= 1 && 10#$port <= 65535)) || { log_msg "端口无效。"; return 1; }
  base="$scheme://$TARGET:$port"
  for item in robots.txt sitemap.xml; do
    { echo "===== $base/$item ====="; curl -sS -L --connect-timeout 4 --max-time 8 "$base/$item" 2>&1 | head -c 12000; echo; echo; } \
      | tee -a "$RUN_DIR/public_files.txt"
  done
  log_msg "结果保存：$RUN_DIR/public_files.txt"
}

local_audit() {
  new_run_dir || return
  {
    echo "# 本机只读审计"; echo "时间: $(date '+%F %T')"; echo "环境: $ENV_NAME"; echo "权限: $ROOT_STATUS"; echo
    echo "## 身份"; id 2>&1; echo
    echo "## 内核"; uname -a 2>&1; echo
    echo "## 监听端口"
    if have ss; then ss -lntup 2>&1; elif have netstat; then netstat -lntup 2>&1; else cat /proc/net/tcp /proc/net/tcp6 /proc/net/udp 2>&1; fi
    echo; echo "## 网络路由"; have ip && ip route 2>&1 || true
    echo; echo "## 进程列表"; (ps -ef 2>/dev/null || ps 2>&1) | head -n 120
  } | tee "$RUN_DIR/local_audit.txt"
  log_msg "只读审计完成：$RUN_DIR/local_audit.txt"
}

account_audit() {
  new_run_dir || return
  {
    echo "# 用户权限与启动项（只读）"; echo "时间: $(date '+%F %T')"; echo
    echo "## 当前身份"; id 2>&1; echo
    echo "## passwd 中 UID 0 账号"
    [[ -r /etc/passwd ]] && awk -F: '$3==0{print $1 ":" $3 ":" $7}' /etc/passwd || echo "当前环境不可读取 /etc/passwd"
    echo; echo "## 当前用户 shell 启动文件"
    for f in "$HOME/.profile" "$HOME/.bashrc" "$HOME/.bash_profile"; do [[ -r "$f" ]] && { echo "--- $f"; tail -n 30 "$f"; }; done
    echo; echo "## 定时任务"
    have crontab && crontab -l 2>&1 || echo "crontab 不可用或无任务"
    echo; echo "## Android Root 启动目录（若有权限）"
    for d in /data/adb/service.d /data/adb/post-fs-data.d; do [[ -d "$d" ]] && ls -la "$d" 2>&1 || true; done
  } | tee "$RUN_DIR/account_audit.txt"
  log_msg "结果保存：$RUN_DIR/account_audit.txt"
}

tool_check() {
  refresh_proxy
  printf '\n环境: %s\n权限: %s\n代理: %s\n\n' "$ENV_NAME" "$ROOT_STATUS" "$PROXY_STATUS"
  local t; for t in bash nmap curl openssl dig host ss ip ps timeout git; do
    if have "$t"; then printf ' [OK] %-12s %s\n' "$t" "$(command -v "$t")"; else printf ' [--] %-12s 未安装\n' "$t"; fi
  done
  printf '\n输出目录: %s\n' "$OUT_BASE"
}

set_target() {
  local v
  read -r -p "输入私有局域网靶机 IPv4 [当前 $TARGET]: " v
  [[ -n "$v" ]] || return
  if is_private_target "$v"; then TARGET="$v"; record_target; log_msg "目标已保存：$TARGET"; else log_msg "拒绝保存：目标必须是私有局域网 IPv4 / localhost。"; fi
}

set_proxy_display() {
  local v host port
  read -r -p "输入本机 SOCKS5 端口（仅 127.0.0.1；留空自动检测）: " v
  if [[ -z "$v" ]]; then PROXY_ENDPOINT=""; : > "$PROXY_FILE"; refresh_proxy; log_msg "已切换为自动检测：$PROXY_STATUS"; return; fi
  if [[ "$v" =~ ^[0-9]+$ ]] && (( 10#$v > 0 && 10#$v <= 65535 )); then
    PROXY_ENDPOINT="127.0.0.1:$v"; printf '%s\n' "$PROXY_ENDPOINT" > "$PROXY_FILE"; refresh_proxy; log_msg "代理状态：$PROXY_STATUS";
  else log_msg "端口无效。"; fi
}

set_output() {
  local v
  read -r -p "输入输出目录 [当前 $OUT_BASE]: " v
  [[ -n "$v" ]] || return
  if mkdir -p "$v" 2>/dev/null && [[ -w "$v" ]]; then OUT_BASE="$v"; printf '%s\n' "$OUT_BASE" > "$OUT_FILE"; log_msg "输出目录已保存。"; else log_msg "目录不可写，未修改。"; fi
}

show_latest() {
  if [[ -s "$OUT_BASE/latest_run.txt" ]]; then
    local p; IFS= read -r p < "$OUT_BASE/latest_run.txt"
    printf '\n最近一次结果目录：%s\n' "$p"
    [[ -d "$p" ]] && ls -lah "$p" | head -n 40 || true
  else
    printf '\n尚无扫描或审计记录。\n'
  fi
}

# First-run bootstrap: install only missing, low-impact base utilities.
missing=0
for c in nmap curl openssl; do have "$c" || missing=1; done
if (( missing )); then
  printf '%s\n' "检测到基础工具缺失，尝试自动安装……"
  install_missing || printf '%s\n' "自动安装未完成；可在菜单中重试或手动安装。"
fi
ensure_output || { echo "无法创建输出目录。" >&2; exit 1; }

while :; do
  show_banner
  read -r -p "输入编号: " choice || choice="0"
  case "$choice" in
    1) scan_nmap ;;
    2) scan_full ;;
    3) dns_check ;;
    4) web_headers ;;
    5) tls_check ;;
    6) web_public_files ;;
    7) local_audit ;;
    8) account_audit ;;
    9) install_missing ;;
    10) update_packages ;;
    11) tool_check ;;
    12) set_target ;;
    13) set_proxy_display ;;
    14) set_output ;;
    15) show_latest ;;
    0) printf '\n已退出 %s。\n' "$APP_NAME"; exit 0 ;;
    *) log_msg "无效选项，请重新输入。" ;;
  esac
  printf '\n按回车返回主面板……'
  read -r _ || true
done
