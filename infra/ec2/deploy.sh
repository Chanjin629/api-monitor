#!/usr/bin/env bash
# 서버에서 지정한 커밋을 배포한다. (docs/02-architecture.md 8.4, docs/08-deploy.md)
#   /opt/api-monitor/infra/ec2/deploy.sh <main에 있는 커밋 번호 40자리>
# 이전 버전으로 되돌릴 때도 이전 커밋 번호로 똑같이 실행한다.
#
# GitHub Actions의 배포 전용 SSH 키는 이 스크립트만 실행할 수 있다(authorized_keys의 command=).
# 그때 커밋 번호는 인자가 아니라 SSH_ORIGINAL_COMMAND로 들어온다.
# 출력은 공개 저장소의 Actions 로그에 남으므로 앱 로그나 비밀 값을 출력하지 않는다.
set -euo pipefail

APP_DIR=/opt/api-monitor
# 이미지 안이 아니라 서버의 파일을 직접 읽는 설정. 바뀌면 컨테이너를 다시 시작해야 반영된다.
CONFIG_DIRS=(infra/prometheus infra/loki infra/alloy infra/grafana)
CONFIG_SERVICES=(prometheus loki alloy grafana)

fail() {
	echo "배포 실패: $*" >&2
	exit 1
}

# .env는 비밀 값, .env.release는 지금 배포한 커밋 번호(IMAGE_TAG)다.
compose() {
	docker compose -f infra/docker-compose.yml --env-file .env --env-file .env.release "$@"
}

start_and_wait() {
	if ! compose up -d --no-build --remove-orphans --wait --wait-timeout 300; then
		compose ps --all --format 'table {{.Service}}\t{{.Status}}' || true
		fail "healthy가 되지 않은 서비스가 있다. 서버에서 로그를 확인한다 (docs/08-deploy.md 문제 해결)"
	fi
}

main() {
	local sha="${1:-${SSH_ORIGINAL_COMMAND:-}}"
	# 정확히 커밋 번호 모양만 받는다. 다른 명령이나 옵션이 끼어들 수 없다.
	[[ "$sha" =~ ^[0-9a-f]{40}$ ]] || fail "커밋 번호 40자리를 지정한다"

	cd "$APP_DIR"
	[[ -f .env ]] || fail "$APP_DIR/.env가 없다"

	# 배포 두 개가 동시에 실행되지 않게 한다.
	exec 9>.git/api-monitor-deploy.lock
	flock -n 9 || fail "다른 배포가 진행 중이다"

	git fetch --quiet origin main
	git merge-base --is-ancestor "$sha" origin/main 2>/dev/null || fail "main에 없는 커밋이다: $sha"

	local previous_commit previous_release=""
	previous_commit="$(git rev-parse HEAD)"
	if [[ -f .env.release ]]; then
		previous_release="$(sed -n 's/^IMAGE_TAG=//p' .env.release)"
	fi
	echo "배포: ${previous_release:-없음} -> $sha"

	# 이미지를 먼저 받는다. 받지 못하면 설정 파일만 되돌리고 끝내므로, 실행 중인 서비스는 그대로다.
	git checkout --quiet --detach "$sha"
	if ! IMAGE_TAG="$sha" docker compose -f infra/docker-compose.yml --env-file .env pull --quiet; then
		git checkout --quiet --detach "$previous_commit"
		fail "이미지를 받지 못했다. 실행 중인 서비스는 바꾸지 않았다"
	fi

	echo "IMAGE_TAG=$sha" >.env.release
	start_and_wait

	if [[ -n "$previous_release" ]] && ! git diff --quiet "$previous_release" "$sha" -- "${CONFIG_DIRS[@]}"; then
		echo "관측 도구 설정이 바뀌어 다시 시작한다"
		compose restart "${CONFIG_SERVICES[@]}"
		start_and_wait
	fi

	# 만든 지 7일이 지났고 쓰지 않는 이미지를 지워 디스크가 차지 않게 한다. 되돌릴 때 필요하면 다시 받는다.
	docker image prune --all --force --filter until=168h >/dev/null

	compose ps --format 'table {{.Service}}\t{{.Status}}'
	echo "배포 완료: $sha"
}

# 배포 중에 git checkout이 이 파일을 바꿔도 괜찮도록, 전체를 함수로 읽은 뒤 실행하고 바로 끝낸다.
main "$@"
exit
