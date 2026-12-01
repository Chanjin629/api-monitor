package com.apimonitor.global.ratelimit

import com.apimonitor.MutableClock
import com.apimonitor.TestcontainersConfiguration
import org.assertj.core.api.Assertions.assertThat
import org.junit.jupiter.api.AfterEach
import org.junit.jupiter.api.BeforeEach
import org.junit.jupiter.api.Test
import org.springframework.beans.factory.annotation.Autowired
import org.springframework.boot.env.YamlPropertySourceLoader
import org.springframework.boot.test.context.SpringBootTest
import org.springframework.boot.test.web.server.LocalServerPort
import org.springframework.context.annotation.Import
import org.springframework.core.io.ClassPathResource
import org.springframework.test.context.DynamicPropertyRegistry
import org.springframework.test.context.DynamicPropertySource
import java.net.URI
import java.net.http.HttpClient
import java.net.http.HttpRequest
import java.net.http.HttpResponse
import java.time.Instant
import java.time.temporal.ChronoUnit
import java.util.concurrent.atomic.AtomicInteger

/**
 * 운영처럼 Caddy 뒤에서 실행될 때, 요청 제한이 Caddy의 IP가 아닌 사용자 IP로 세는지 확인한다.
 *
 * MockMvc는 Tomcat을 거치지 않으므로 실제 서버를 띄워 HTTP로 요청한다.
 * 테스트의 요청은 127.0.0.1(내부망)에서 오므로, Tomcat이 Caddy가 보낸 요청처럼 X-Forwarded-For를 믿는다.
 * forward-headers-strategy는 application-prod.yml의 값을 그대로 읽어 쓴다. 운영 설정이 바뀌면 이 테스트가 알려 준다.
 */
@Import(TestcontainersConfiguration::class)
@SpringBootTest(
    webEnvironment = SpringBootTest.WebEnvironment.RANDOM_PORT,
    properties = [
        "ratelimit.enabled=true",
        // application-test.yml은 관리 포트를 8080으로 두므로, 실제 포트를 여는 이 테스트에서는 끈다.
        "management.server.port=-1",
    ],
)
class ForwardedClientIpTest(
    @LocalServerPort private val port: Int,
    @Autowired private val clock: MutableClock,
) {

    private val http = HttpClient.newHttpClient()

    /** 1분 칸이 테스트 도중 바뀌면 횟수가 0부터 다시 세어지므로, 시각을 분의 30초 지점에 고정한다. */
    @BeforeEach
    fun fixClock() = clock.fixAt(Instant.now().truncatedTo(ChronoUnit.MINUTES).plusSeconds(30))

    @AfterEach
    fun reset() = clock.reset()

    @Test
    fun `Caddy가 넘겨 준 X-Forwarded-For의 IP로 센다`() {
        val user = newIp()
        repeat(10) { assertThat(demoLogin(forwardedFor = user)).isEqualTo(200) }

        assertThat(demoLogin(forwardedFor = user)).isEqualTo(429)
        // 같은 Caddy(127.0.0.1)를 거쳐도 다른 사용자는 따로 센다.
        assertThat(demoLogin(forwardedFor = newIp())).isEqualTo(200)
    }

    @Test
    fun `사용자가 앞에 붙여 보낸 위조 값은 무시하고 프록시가 붙인 마지막 IP로 센다`() {
        val user = newIp()
        // 프록시가 클라이언트 값 뒤에 실제 IP를 붙이는 경우다. 앞쪽 값을 바꿔도 같은 사람으로 센다.
        repeat(10) { i -> assertThat(demoLogin(forwardedFor = "198.51.100.$i, $user")).isEqualTo(200) }

        assertThat(demoLogin(forwardedFor = "198.51.100.99, $user")).isEqualTo(429)
    }

    private fun demoLogin(forwardedFor: String): Int {
        val request = HttpRequest.newBuilder(URI.create("http://127.0.0.1:$port/api/v1/auth/demo"))
            .header("X-Forwarded-For", forwardedFor)
            .header("X-Forwarded-Proto", "https")
            .POST(HttpRequest.BodyPublishers.noBody())
            .build()
        return http.send(request, HttpResponse.BodyHandlers.discarding()).statusCode()
    }

    /** 문서용 예약 대역(203.0.113.0/24)에서 테스트마다 다른 IP를 만든다. RateLimitApiTest와 대역을 나눈다. */
    private fun newIp(): String = "203.0.113.${counter.incrementAndGet()}"

    companion object {
        private val counter = AtomicInteger()

        @JvmStatic
        @DynamicPropertySource
        fun prodForwardHeaders(registry: DynamicPropertyRegistry) {
            val prod = YamlPropertySourceLoader().load("prod", ClassPathResource("application-prod.yml")).single()
            val strategy = requireNotNull(prod.getProperty("server.forward-headers-strategy")) {
                "application-prod.yml에 server.forward-headers-strategy가 없다"
            }
            registry.add("server.forward-headers-strategy") { strategy }
        }
    }
}
