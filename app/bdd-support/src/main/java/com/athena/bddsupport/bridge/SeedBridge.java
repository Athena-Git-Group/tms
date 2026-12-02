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
 * 只聽 127.0.0.1、沒有驗證，而且能直接改資料庫，只在本機跑員工 App 驗收時啟動。
 * 時間參數傳 ISO-8601 字串；回傳的物件（例如 CreatedStaff）整個轉成 JSON，傳回來當參數時再轉回物件。
 */
public final class SeedBridge {

    static final int DEFAULT_PORT = 9098;

    private final BackendChannel backend;
    private final ObjectMapper json = new ObjectMapper()
            .registerModule(new JavaTimeModule())
            .disable(SerializationFeature.WRITE_DATES_AS_TIMESTAMPS)
            .disable(DeserializationFeature.ADJUST_DATES_TO_CONTEXT_TIME_ZONE);

    SeedBridge(BackendChannel backend) {
        this.backend = backend;
    }

    public static void main(String[] args) throws IOException {
        int port = Integer.parseInt(System.getenv().getOrDefault("SEED_BRIDGE_PORT", String.valueOf(DEFAULT_PORT)));
        SeedBridge bridge = new SeedBridge(new BackendChannel());
        HttpServer server = HttpServer.create(new InetSocketAddress(InetAddress.getLoopbackAddress(), port), 0);
        server.createContext("/call", bridge::handle);
        server.createContext("/health", exchange -> respond(exchange, 200, "ok".getBytes(StandardCharsets.UTF_8)));
        // 步驟是一句一句依序呼叫的；單一執行緒讓資料準備的先後跟劇本寫的一樣。
        server.setExecutor(Executors.newSingleThreadExecutor());
        server.start();
        System.out.println("seed bridge on 127.0.0.1:" + port);
    }

    private void handle(HttpExchange exchange) throws IOException {
        int status = 200;
        byte[] out;
        try {
            JsonNode call = json.readTree(exchange.getRequestBody());
            out = json.writeValueAsBytes(invoke(call.path("method").asText(), call.path("args")));
        } catch (InvocationTargetException e) {
            status = 500;
            out = String.valueOf(e.getCause()).getBytes(StandardCharsets.UTF_8);
        } catch (Exception e) {
            status = 400;
            out = String.valueOf(e).getBytes(StandardCharsets.UTF_8);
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

    private static void respond(HttpExchange exchange, int status, byte[] body) throws IOException {
        exchange.getResponseHeaders().set("Content-Type", "application/json; charset=utf-8");
        exchange.sendResponseHeaders(status, body.length);
        exchange.getResponseBody().write(body);
        exchange.close();
    }
}
