#!/usr/bin/env bash
# 새 EC2 서버(Ubuntu 24.04, x86_64)에서 한 번 실행하는 초기 설정. (docs/08-deploy.md)
#   sudo bash setup.sh
# Docker 설치, swap 2GB, 저장소 clone, 비밀 값을 채운 .env 생성까지 한다.
# 여러 번 실행해도 된다. 이미 있는 .env와 저장소는 바꾸지 않는다.
set -euo pipefail

REPO_URL="${REPO_URL:-https://github.com/Chanjin629/api-monitor.git}"
APP_DIR=/opt/api-monitor
APP_USER="${SUDO_USER:-ubuntu}"

step() { echo "==> $*"; }
fail() {
	echo "설정 실패: $*" >&2
	exit 1
}

[[ "$(id -u)" -eq 0 ]] || fail "sudo로 실행한다: sudo bash setup.sh"
id "$APP_USER" >/dev/null 2>&1 || fail "사용자 $APP_USER가 없다"
# GitHub Actions에서 만드는 이미지가 x86_64(amd64)용이다. ARM 인스턴스(t4g 등)에서는 실행되지 않는다.
[[ "$(dpkg --print-architecture)" == amd64 ]] || fail "x86_64 인스턴스(t3 등)가 필요하다"
# shellcheck source=/dev/null
. /etc/os-release
[[ "$ID" == ubuntu ]] || fail "Ubuntu가 필요하다 (현재: $ID)"

step "Docker 설치 (Docker 공식 저장소)"
export DEBIAN_FRONTEND=noninteractive
apt-get update -qq
apt-get install -y -qq ca-certificates curl git openssl >/dev/null
install -m 0755 -d /etc/apt/keyrings
curl -fsSL https://download.docker.com/linux/ubuntu/gpg -o /etc/apt/keyrings/docker.asc
chmod a+r /etc/apt/keyrings/docker.asc
echo "deb [arch=amd64 signed-by=/etc/apt/keyrings/docker.asc] https://download.docker.com/linux/ubuntu $VERSION_CODENAME stable" \
	>/etc/apt/sources.list.d/docker.list
apt-get update -qq
apt-get install -y -qq docker-ce docker-ce-cli containerd.io docker-buildx-plugin docker-compose-plugin >/dev/null
# sudo 없이 docker를 쓰게 한다. docker 그룹은 사실상 관리자 권한이므로 이 사용자만 넣는다.
usermod -aG docker "$APP_USER"

step "swap 2GB (메모리가 잠깐 모자랄 때 디스크를 대신 써서 앱이 강제 종료되는 것을 막는다)"
if [[ -n "$(swapon --show --noheadings)" ]]; then
	echo "이미 swap이 있어 건너뛴다"
else
	fallocate -l 2G /swapfile
	chmod 600 /swapfile
	mkswap /swapfile >/dev/null
	swapon /swapfile
	grep -q '^/swapfile ' /etc/fstab || echo '/swapfile none swap sw 0 0' >>/etc/fstab
fi

step "저장소 clone: $APP_DIR"
if [[ -d "$APP_DIR/.git" ]]; then
	echo "이미 있어 건너뛴다"
else
	install -d -o "$APP_USER" -g "$APP_USER" "$APP_DIR"
	sudo -u "$APP_USER" git clone --quiet "$REPO_URL" "$APP_DIR"
fi

step ".env 생성 (비밀번호와 키는 무작위 값으로 채운다)"
if [[ -f "$APP_DIR/.env" ]]; then
	# CRYPTO_SECRET이 바뀌면 저장된 요청 헤더와 Webhook 주소를 복호화할 수 없으므로 절대 덮어쓰지 않는다.
	echo "이미 있어 건너뛴다"
else
	set_value() { sed -i "s|^$1=.*|$1=$2|" "$APP_DIR/.env"; }
	install -m 600 -o "$APP_USER" -g "$APP_USER" "$APP_DIR/.env.example" "$APP_DIR/.env"
	set_value DB_PASSWORD "$(openssl rand -hex 24)"
	set_value REDIS_PASSWORD "$(openssl rand -hex 24)"
	set_value GRAFANA_ADMIN_PASSWORD "$(openssl rand -hex 24)"
	set_value JWT_SECRET "$(openssl rand -base64 32)"
	set_value CRYPTO_SECRET "$(openssl rand -base64 32)"
	# sed -i는 파일을 새로 만들므로 소유자와 권한을 다시 맞춘다.
	chown "$APP_USER:$APP_USER" "$APP_DIR/.env"
	chmod 600 "$APP_DIR/.env"
fi

cat <<DONE

초기 설정 완료. 남은 일:
  1. 서버에서 로그아웃했다가 다시 접속한다 (docker 권한 적용)
  2. $APP_DIR/.env에 SITE_DOMAIN, GITHUB_CLIENT_ID, GITHUB_CLIENT_SECRET을 채운다
  3. .env를 안전한 곳에 백업한다 (특히 CRYPTO_SECRET)
  4. docs/08-deploy.md의 "첫 배포"를 진행한다
DONE
