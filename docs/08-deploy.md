# 08. EC2 배포 절차

서버를 만드는 날 위에서부터 따라 하는 문서다. 구조와 결정 이유는 [아키텍처 8장](02-architecture.md)에 있다.

코드, 이미지, 스크립트는 준비되어 있다. 이 문서에서 하는 일은 **서버 만들기, 값 넣기, 첫 배포, 확인**이다.

## 0. 미리 정할 것

| 항목 | 선택 |
| --- | --- |
| 도메인 | HTTPS 인증서를 받으려면 필요하다. 직접 산 도메인을 권장한다. 잠깐 확인만 할 때는 IP가 들어간 무료 주소(`203-0-113-10.sslip.io` 형식)도 쓸 수 있지만, 여러 사람이 함께 쓰는 주소라 인증서 발급 한도에 걸릴 수 있다 |
| 배포 방법 | **자동**: `main`에 푸시하면 GitHub Actions가 배포한다. SSH 포트를 모든 IP에 열어야 한다. **수동**: PC에서 명령 한 줄로 배포한다. SSH 포트를 내 IP에만 연다 |
| 비용 | 서버, 디스크, 공인 IPv4 주소에 요금이 나온다. 만들기 전에 [AWS 요금 계산기](https://calculator.aws/)로 확인하고, AWS Budgets에 예산 알림을 걸어 둔다 |

## 1. EC2 만들기

AWS 콘솔 → EC2 → 인스턴스 시작

| 설정 | 값 |
| --- | --- |
| AMI | Ubuntu Server 24.04 LTS, **64비트(x86)**. ARM(t4g)에서는 이미지가 실행되지 않는다 |
| 인스턴스 유형 | `t3.medium` (메모리 4GB) |
| 키 페어 | 새로 만들고 `.pem` 파일을 안전한 곳에 보관한다 (내가 접속할 때 쓰는 키) |
| 스토리지 | gp3 30GB, 암호화 켬 |
| 고급 세부 정보 → 메타데이터 버전 | V2만 (토큰 필수) |
| 고급 세부 정보 → 메타데이터 응답 홉 제한 | `1`. 컨테이너가 서버의 AWS 권한 정보에 접근하지 못한다. 앱의 SSRF 방어에 더한 두 번째 방어선이다 |

보안 그룹(EC2의 방화벽) 인바운드 규칙:

| 포트 | 소스 |
| --- | --- |
| 80 (TCP), 443 (TCP), 443 (UDP) | `0.0.0.0/0` |
| 22 (TCP) | 자동 배포: `0.0.0.0/0` / 수동 배포: 내 IP |

3000(Grafana), 3306, 6379, 8080, 8081은 열지 않는다.

이어서 **탄력적 IP**를 만들어 인스턴스에 연결한다. 연결하지 않으면 서버를 껐다 켤 때 IP가 바뀐다.

## 2. 도메인 연결

도메인 관리 화면에서 A 레코드를 탄력적 IP로 만든다. PC에서 탄력적 IP가 나오면 다음으로 넘어간다.

```bash
nslookup 도메인
```

인증서는 첫 배포 때 Caddy가 발급받는다. 도메인이 서버를 가리키지 않은 채 배포하면 발급에 실패한다.

## 3. 운영용 GitHub OAuth App

[GitHub 개발자 설정](https://github.com/settings/developers)에서 개발용과 별도로 새 OAuth App을 만든다.

- Homepage URL: `https://도메인`
- Authorization callback URL: `https://도메인/login/oauth2/code/github`

Client ID와 Client Secret은 5번에서 서버에만 넣는다.

## 4. 서버 초기 설정

PC에서 접속한다.

```bash
ssh -i 키파일.pem ubuntu@탄력적IP
```

서버에서 실행한다. Docker 설치, swap 2GB, 저장소 clone(`/opt/api-monitor`), 무작위 비밀번호를 채운 `.env` 생성까지 한다.

```bash
curl -fsSL https://raw.githubusercontent.com/Chanjin629/api-monitor/main/infra/ec2/setup.sh -o setup.sh
sudo bash setup.sh
```

끝나면 `exit`로 나갔다가 다시 접속한다. 그래야 `docker` 권한이 적용된다.

비밀번호 로그인이 꺼져 있는지 확인한다. `passwordauthentication no`가 나와야 한다.

```bash
sudo sshd -T | grep -i passwordauthentication
```

## 5. 서버 값 넣기

```bash
nano /opt/api-monitor/.env
```

- `SITE_DOMAIN`: 도메인만 쓴다 (`https://` 없이)
- `GITHUB_CLIENT_ID`, `GITHUB_CLIENT_SECRET`: 3번의 값

나머지 비밀번호와 키는 이미 채워져 있다. **`.env` 내용을 비밀번호 관리자 같은 안전한 곳에 백업한다.** `CRYPTO_SECRET`을 잃으면 저장된 요청 헤더와 Webhook 주소를 복호화할 수 없다.

## 6. 첫 배포

이미지는 CD Workflow가 `main` 커밋마다 GHCR에 올려 둔다. [Actions의 CD](https://github.com/Chanjin629/api-monitor/actions/workflows/cd.yml)에서 최신 커밋의 "Build and push images"가 성공했는지 확인한다.

서버에서 `main`의 최신 커밋을 배포한다.

```bash
cd /opt/api-monitor && git fetch origin main && infra/ec2/deploy.sh "$(git rev-parse origin/main)"
```

처음에는 이미지를 모두 받느라 몇 분 걸린다. `배포 완료`가 나오면 7번으로 넘어간다.

## 7. 배포 후 확인

PC에서는 확인할 수 없어서 서버를 띄운 뒤로 미룬 항목이다.

- [ ] `https://도메인`이 인증서 경고 없이 열린다 (Let's Encrypt 발급)
- [ ] 화면에서 데모 로그인, 대시보드, 그래프가 보이고 브라우저 콘솔에 CSP 오류가 없다
- [ ] GitHub 로그인이 되고, 새로고침해도 로그인이 유지된다
- [ ] 개발자 도구 → Application → Cookies에서 Refresh Token 쿠키에 `Secure`, `HttpOnly`가 있다
- [ ] 모니터를 등록하면 1분 안에 검사 결과가 나오고, Discord 테스트 메시지가 온다
- [ ] 앱이 실제 접속 IP를 본다. 데모 로그인 뒤 1분 안에 아래를 실행해 `rl:demo-login:ip:` 뒤에 내 공인 IP가 나오는지 본다. `172.`로 시작하는 주소가 나오면 모든 사용자가 한 사람으로 세어지므로 공개 전에 고쳐야 한다

```bash
cd /opt/api-monitor && docker compose -f infra/docker-compose.yml --env-file .env --env-file .env.release exec redis sh -c 'REDISCLI_AUTH="$REDIS_PASSWORD" redis-cli --scan'
```

- [ ] PC에서 `http://탄력적IP:3000`, `:8080`, `:8081`이 열리지 않는다
- [ ] 서버를 재부팅(`sudo reboot`)해도 몇 분 뒤 서비스가 스스로 다시 뜬다

## 8. 자동 배포 켜기 (선택)

### 배포 전용 키 만들기

내 접속 키(`.pem`)를 GitHub에 넣지 않는다. 서버에서 배포 전용 키를 만들고, 이 키로는 `deploy.sh`만 실행되게 한다.

```bash
ssh-keygen -t ed25519 -N '' -C github-actions-deploy -f ~/deploy_key
echo "restrict,command=\"/opt/api-monitor/infra/ec2/deploy.sh\" $(cat ~/deploy_key.pub)" >> ~/.ssh/authorized_keys
```

### GitHub에 값 등록

저장소 → Settings → Secrets and variables → Actions

| 종류 | 이름 | 값 |
| --- | --- | --- |
| Secret | `EC2_HOST` | 탄력적 IP |
| Secret | `EC2_SSH_KEY` | `cat ~/deploy_key`의 출력 전체 (BEGIN, END 줄 포함) |
| Secret | `EC2_KNOWN_HOSTS` | 아래 명령의 출력 한 줄 |
| Variable | `SITE_DOMAIN` | 도메인 |
| Variable | `DEPLOY_ENABLED` | `true`. **마지막에 등록한다** |

```bash
echo "탄력적IP $(cut -d' ' -f1,2 /etc/ssh/ssh_host_ed25519_key.pub)"
```

등록했으면 서버에 남은 개인 키를 지운다.

```bash
rm ~/deploy_key ~/deploy_key.pub
```

Actions → CD → Run workflow로 한 번 실행해 "Deploy to EC2"까지 성공하는지 확인한다. 이후에는 `main`에 푸시하고 CI가 통과하면 자동으로 배포된다. 멈추려면 `DEPLOY_ENABLED`를 지우거나 `false`로 바꾼다.

## 9. 운영 명령

서버에서 자주 쓰는 긴 명령은 별칭으로 등록해 둔다.

```bash
echo "alias dc='docker compose -f /opt/api-monitor/infra/docker-compose.yml --env-file /opt/api-monitor/.env --env-file /opt/api-monitor/.env.release'" >> ~/.bashrc && source ~/.bashrc
```

| 할 일 | 명령 |
| --- | --- |
| 상태 보기 | `dc ps` |
| 앱 로그 보기 | `dc logs -f --tail 100 app` |
| 지금 배포된 커밋 | `cat /opt/api-monitor/.env.release` |
| `.env`를 바꾼 뒤 적용 | `dc up -d --no-build --wait` |
| Grafana 보기 | PC에서 `ssh -i 키파일.pem -L 3000:127.0.0.1:3000 ubuntu@탄력적IP`, 브라우저에서 `http://localhost:3000` |

이미 만들어진 DB의 비밀번호는 `.env`의 `DB_PASSWORD`를 바꿔도 바뀌지 않는다. 앱만 새 비밀번호를 써서 접속에 실패하므로 바꾸지 않는다.

### PC에서 수동 배포

```bash
ssh -i 키파일.pem ubuntu@탄력적IP /opt/api-monitor/infra/ec2/deploy.sh 커밋번호40자리
```

### 이전 버전으로 되돌리기

이전 커밋 번호로 `deploy.sh`를 다시 실행한다. 자동 배포가 켜져 있으면 다음 푸시 때 다시 최신으로 배포되므로, 먼저 `DEPLOY_ENABLED`를 `false`로 바꾼다.

**DB 스키마는 되돌아가지 않는다.** 그 사이에 `backend/src/main/resources/db/migration`에 파일이 추가되었다면, 이전 코드가 새 스키마에서도 동작하는지 먼저 확인한다.

### DB 백업

자동 백업은 없다. 스키마가 바뀌는 배포 전에는 직접 받아 둔다. 백업에는 회원 정보가 들어 있으므로 저장소에 올리지 않는다.

```bash
dc exec -T mariadb sh -c 'mariadb-dump --single-transaction -u"$MARIADB_USER" -p"$MARIADB_PASSWORD" "$MARIADB_DATABASE"' | gzip > ~/backup-$(date +%F).sql.gz
```

복원은 앱을 멈추고 한다. 지금 DB 내용을 백업 시점의 내용으로 덮어쓴다.

```bash
dc stop app
gunzip -c ~/backup-날짜.sql.gz | dc exec -T mariadb sh -c 'mariadb -u"$MARIADB_USER" -p"$MARIADB_PASSWORD" "$MARIADB_DATABASE"'
dc up -d --no-build --wait
```

## 10. 문제 해결

| 증상 | 확인할 것 |
| --- | --- |
| `이미지를 받지 못했다` | CD의 "Build and push images"가 그 커밋에서 성공했는지, GHCR 이미지가 공개(Public)인지 |
| `healthy가 되지 않은 서비스가 있다` | `dc ps`로 서비스를 찾고 `dc logs --tail 100 서비스이름`. 앱은 `.env` 값 오류가 가장 흔하다 |
| 인증서 경고, HTTPS 접속 실패 | `dc logs caddy`. 도메인이 탄력적 IP를 가리키는지, 80·443이 열려 있는지 |
| GitHub 로그인 `redirect_uri` 오류 | OAuth App의 callback URL이 `https://도메인/login/oauth2/code/github`와 정확히 같은지 |
| Actions에서 `Host key verification failed` | `EC2_KNOWN_HOSTS`의 IP가 `EC2_HOST`와 같은지. 서버를 새로 만들었다면 다시 등록한다 |
| Actions에서 접속 시간 초과 | 보안 그룹에서 22번이 열려 있는지 |
| 메모리 부족으로 재시작 | `free -m`, `docker stats --no-stream` |

## 11. 서버 정리

쓰지 않을 때는 요금이 계속 나오지 않도록 `DEPLOY_ENABLED`를 `false`로 바꾸고 인스턴스를 종료(삭제)한 뒤, **탄력적 IP를 릴리스**한다. 인스턴스를 중지만 하면 디스크와 IP 요금은 계속 나온다. 종료하면 DB도 함께 지워지므로 필요하면 먼저 백업한다.
