package com.athena.bddsupport.bridge;

import com.athena.bddsupport.BackendChannel;
import com.fasterxml.jackson.databind.DeserializationFeature;
import com.fasterxml.jackson.databind.JsonNode;
import com.fasterxml.jackson.databind.ObjectMapper;
import com.fasterxml.jackson.databind.SerializationFeature;
import com.fasterxml.jackson.datatype.jsr310.JavaTimeModule;
import com.sun.net.httpserver.HttpExchange;
import com.sun.net.httpserver.HttpServer;

import java.io.IOException;
import java.lang.reflect.InvocationTargetException;
import java.lang.reflect.Method;
import java.net.InetAddress;
import java.net.InetSocketAddress;
import java.security.MessageDigest;
import java.nio.charset.StandardCharsets;
import java.util.ArrayList;
import java.util.List;
import java.util.concurrent.Executors;

/**
 * 讓員工 App 主線（Dart 寫的步驟）重用 {@link BackendChannel}：收方法名與參數，轉呼叫同名的 public 方法，
 * 回傳 JSON。
 *
 * <pre>POST /call {"method":"createStaff","args":["阿美","housekeeping","housekeeping","active"]}</pre>
 *
 * 只聽 127.0.0.1，而且能直接改資料庫，只在本機跑員工 App 驗收時啟動。
 * {@code /call} 要帶 {@value #TOKEN_HEADER} 標頭，值是啟動時環境變數 {@code SEED_BRIDGE_TOKEN} 給的那一串
 * （{@code app/mobile/run-bdd.sh} 每一輪隨機產生）；沒帶或不對就回 401。這擋住本機瀏覽器裡的網頁跨站呼叫：
 * 瀏覽器不會在跨站請求裡自己加這個標頭，要加就得先過 CORS 預檢，而這裡不回應預檢。
 * {@code /health} 不需要 token，只回 {@code ok}，讓啟動腳本做就緒檢查。
 * 時間參數傳 ISO-8601 字串；回傳的物件（例如 CreatedStaff）整個轉成 JSON，傳回來當參數時再轉回物件。
 */
public final class SeedBridge {

    static final int DEFAULT_PORT = 9098;

    static final String TOKEN_HEADER = "X-Seed-Bridge-Token";

    private final BackendChannel backend;
    private final byte[] token;
    private final ObjectMapper json = new ObjectMapper()
            .registerModule(new JavaTimeModule())
            .disable(SerializationFeature.WRITE_DATES_AS_TIMESTAMPS)
            .disable(DeserializationFeature.ADJUST_DATES_TO_CONTEXT_TIME_ZONE);

    SeedBridge(BackendChannel backend, String token) {
        this.backend = backend;
        this.token = token.getBytes(StandardCharsets.UTF_8);
    }

    public static void main(String[] args) throws IOException {
        int port = Integer.parseInt(System.getenv().getOrDefault("SEED_BRIDGE_PORT", String.valueOf(DEFAULT_PORT)));
        String token = System.getenv().getOrDefault("SEED_BRIDGE_TOKEN", "");
        if (token.isBlank()) {
            System.err.println("沒有設定 SEED_BRIDGE_TOKEN，不啟動。請用 app/bdd-support/run-bridge.sh 或 app/mobile/run-bdd.sh 啟動。");
            System.exit(2);
        }
        SeedBridge bridge = new SeedBridge(new BackendChannel(), token);
        HttpServer server = HttpServer.create(new InetSocketAddress(InetAddress.getLoopbackAddress(), port), 0);
        server.createContext("/call", bridge::handle);
        server.createContext("/health", exchange -> respond(exchange, 200, "ok".getBytes(StandardCharsets.UTF_8)));
        // 步驟是一句一句依序呼叫的；單一執行緒讓資料準備的先後跟劇本寫的一樣。
        server.setExecutor(Executors.newSingleThreadExecutor());
        server.start();
        System.out.println("seed bridge on 127.0.0.1:" + port);
    }

    private void handle(HttpExchange exchange) throws IOException {
        if (!"POST".equals(exchange.getRequestMethod())) {
            respond(exchange, 405, "只收 POST".getBytes(StandardCharsets.UTF_8));
            return;
        }
        String presented = exchange.getRequestHeaders().getFirst(TOKEN_HEADER);
        if (presented == null || !MessageDigest.isEqual(token, presented.getBytes(StandardCharsets.UTF_8))) {
            exchange.getRequestBody().readAllBytes();
            respond(exchange, 401, ("缺少或不正確的 " + TOKEN_HEADER + " 標頭。用 app/mobile/run-bdd.sh 跑，"
                    + "或把啟動橋接服務時的 SEED_BRIDGE_TOKEN 經 --dart-define=SEED_BRIDGE_TOKEN 帶給 App。")
                    .getBytes(StandardCharsets.UTF_8));
            return;
        }
        int status = 200;
        byte[] out;
        try {
            JsonNode call = json.readTree(exchange.getRequestBody());
            out = json.writeValueAsBytes(invoke(call.path("method").asText(), call.path("args")));
        } catch (InvocationTargetException e) {
            // BackendChannel 自己丟的錯：堆疊印到 stderr（run-bdd.sh 收進 bridge.log），回應本文帶整條 cause 鏈，
            // 例如 PostgreSQL 的實際錯誤訊息不會只剩外層包裝的那一句。
            status = 500;
            Throwable cause = e.getCause() == null ? e : e.getCause();
            System.err.println("[seed bridge] 呼叫失敗：");
            cause.printStackTrace(System.err);
            out = causeChain(cause).getBytes(StandardCharsets.UTF_8);
        } catch (Exception e) {
            status = 400;
            System.err.println("[seed bridge] 請求無法執行：");
            e.printStackTrace(System.err);
            out = causeChain(e).getBytes(StandardCharsets.UTF_8);
        }
        respond(exchange, status, out);
    }

    Object invoke(String name, JsonNode argv) throws InvocationTargetException, IllegalAccessException {
        Method target = null;
        Object[] targetArgs = null;
        List<String> rejected = new ArrayList<>();
        for (Method candidate : BackendChannel.class.getMethods()) {
            if (!candidate.getName().equals(name) || candidate.getParameterCount() != argv.size()) {
                continue;
            }
            Object[] converted;
            try {
                converted = convert(candidate, argv);
            } catch (IllegalArgumentException e) {
                rejected.add(candidate.toGenericString() + "：" + e.getMessage());
                continue;
            }
            if (target != null) {
                // 不猜：同名、同參數個數、參數又都轉得過去的方法不只一個時，呼叫端要換一個不會混淆的方法。
                throw new IllegalArgumentException("參數對得上的方法不只一個：" + target.toGenericString()
                        + " 與 " + candidate.toGenericString());
            }
            target = candidate;
            targetArgs = converted;
        }
        if (target == null) {
            throw new IllegalArgumentException("找不到方法：" + name + "/" + argv.size()
                    + (rejected.isEmpty() ? "" : "；參數轉不過去：" + rejected));
        }
        return target.invoke(backend, targetArgs);
    }

    private Object[] convert(Method method, JsonNode argv) {
        Object[] converted = new Object[argv.size()];
        for (int i = 0; i < argv.size(); i++) {
            converted[i] = json.convertValue(argv.get(i), json.constructType(method.getGenericParameterTypes()[i]));
        }
        return converted;
    }

    static String causeChain(Throwable error) {
        StringBuilder text = new StringBuilder(String.valueOf(error));
        Throwable seen = error;
        for (Throwable next = error.getCause(); next != null && next != seen; next = next.getCause()) {
            text.append("\n  caused by: ").append(next);
            seen = next;
        }
        return text.toString();
    }

    private static void respond(HttpExchange exchange, int status, byte[] body) throws IOException {
        exchange.getResponseHeaders().set("Content-Type", "application/json; charset=utf-8");
        exchange.sendResponseHeaders(status, body.length);
        exchange.getResponseBody().write(body);
        exchange.close();
    }
}
