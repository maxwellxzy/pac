#!/bin/sh
set -eu

if [ "$(id -u)" -ne 0 ]; then echo "Run as root" >&2; exit 1; fi

default_server_url="https://status.dongshan.tech"
server_url="${VPS_STATUS_SERVER:-$default_server_url}"
server_url="${server_url%/}"
case "$(uname -m)" in
  x86_64|amd64)
    agent_url="https://pac.disbaidu.com/vps-agent-amd64"
    agent_sha256="63ee5e4a21c054cf05d3266ec80ea9c5f06d652df5da1da2697ac6a9e83a807a"
    ;;
  *)
    echo "Unsupported architecture: $(uname -m). The published installer currently supports amd64 only." >&2
    exit 1
    ;;
esac

enroll_code=""
if [ ! -s /etc/vps-status/agent.json ]; then
  if [ -z "${VPS_STATUS_SERVER:-}" ]; then
    printf "请输入中心端地址 [默认 %s]: " "$server_url" >&2
    IFS= read -r input_server
    if [ -n "$input_server" ]; then
      server_url="${input_server%/}"
    fi
  fi
  printf "请输入一次性注册码: " >&2
  IFS= read -r enroll_code
  if [ -z "$enroll_code" ]; then echo "注册码不能为空" >&2; exit 1; fi
fi

export DEBIAN_FRONTEND=noninteractive
apt-get update
apt-get install -y --no-install-recommends ca-certificates curl vnstat
tmp_dir="$(mktemp -d)"
trap 'rm -rf "$tmp_dir"' EXIT INT TERM
curl --fail --location --proto '=https' --tlsv1.2 "$agent_url" -o "$tmp_dir/vps-status-agent"
actual="$(sha256sum "$tmp_dir/vps-status-agent" | awk '{print $1}')"
if [ "$actual" != "$agent_sha256" ]; then echo "Agent checksum mismatch" >&2; exit 1; fi
install -m 0755 "$tmp_dir/vps-status-agent" /usr/local/bin/vps-status-agent
install -d -m 0700 /etc/vps-status

if [ ! -s /etc/vps-status/agent.json ]; then
  /usr/local/bin/vps-status-agent --config /etc/vps-status/agent.json --server "$server_url" --enroll-code "$enroll_code"
fi

install -m 0644 /dev/null /etc/systemd/system/vps-status-agent.service
sed -e 's/^  //' > /etc/systemd/system/vps-status-agent.service <<'UNIT'
  [Unit]
  Description=VPS Status monitoring agent
  After=network-online.target vnstat.service
  Wants=network-online.target

  [Service]
  Type=simple
  EnvironmentFile=-/etc/vps-status/agent.env
  ExecStart=/usr/local/bin/vps-status-agent --config /etc/vps-status/agent.json
  Restart=on-failure
  RestartSec=10
  NoNewPrivileges=true
  ProtectHome=true
  PrivateTmp=true
  ProtectKernelTunables=true
  ProtectControlGroups=true
  ReadWritePaths=/etc/vps-status /etc/vnstat.conf

  [Install]
  WantedBy=multi-user.target
UNIT
systemctl daemon-reload
systemctl enable --now vnstat vps-status-agent
echo "VPS Status agent installed and running."
