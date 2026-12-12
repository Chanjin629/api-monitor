# 앱 이미지. 빌드 컨텍스트는 저장소 루트다: docker build -f backend/Dockerfile .
# 1단계(JDK)에서 jar를 만들고, 2단계(JRE)에는 실행에 필요한 것만 담아 이미지를 작게 한다. (docs/02-architecture.md 8장)

# ---------- 1단계: 빌드 ----------
FROM eclipse-temurin:21.0.13.1_2-jdk-noble AS build
WORKDIR /workspace

# 의존성 목록이 바뀌지 않으면 아래 다운로드 단계를 캐시에서 재사용한다. 소스만 고치면 다시 받지 않는다.
COPY backend/gradlew backend/settings.gradle.kts backend/build.gradle.kts ./
COPY backend/gradle ./gradle
RUN ./gradlew dependencies --no-daemon -q > /dev/null

# 테스트는 CI와 로컬에서 Testcontainers로 실행하므로 이미지 빌드에서는 건너뛴다.
COPY backend/src ./src
RUN ./gradlew bootJar --no-daemon -q -x test \
    && cp build/libs/*-SNAPSHOT.jar app.jar

# ---------- 2단계: 실행 ----------
FROM eclipse-temurin:21.0.13.1_2-jre-noble

# root가 아닌 전용 사용자로 실행한다. 앱이 뚫려도 컨테이너 안에서 할 수 있는 일을 줄인다.
# 로그 폴더는 Alloy와 함께 쓰는 볼륨이 연결되는 곳이다. 처음 만들어지는 볼륨은 이 폴더의 소유자를 그대로 쓴다.
RUN groupadd --system app \
    && useradd --system --gid app --no-create-home app \
    && mkdir -p /var/log/api-monitor \
    && chown app:app /var/log/api-monitor

WORKDIR /app
COPY --from=build /workspace/app.jar app.jar
USER app

# JVM 힙을 컨테이너 메모리 한도의 75%로 맞춘다. 나머지는 스레드·메타데이터 등 힙 밖 메모리에 쓴다.
ENV JAVA_TOOL_OPTIONS="-XX:MaxRAMPercentage=75 -XX:+ExitOnOutOfMemoryError"

# 8080: API (Caddy가 연결), 8081: Actuator 관리 포트 (Prometheus와 healthcheck만 내부망에서 접근)
EXPOSE 8080 8081

# DB 연결까지 포함한 상태를 관리 포트로 확인한다. 시작(Flyway 등)에 시간이 걸리므로 처음 60초는 실패를 세지 않는다.
HEALTHCHECK --interval=10s --timeout=3s --start-period=60s --retries=3 \
    CMD curl -fsS http://localhost:8081/actuator/health > /dev/null || exit 1

ENTRYPOINT ["java", "-jar", "/app/app.jar"]
