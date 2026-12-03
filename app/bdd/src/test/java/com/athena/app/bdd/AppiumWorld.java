package com.athena.app.bdd;

import com.athena.bddsupport.BackendChannel;
import com.fasterxml.jackson.databind.JsonNode;
import io.appium.java_client.AppiumBy;
import io.appium.java_client.AppiumDriver;
import io.appium.java_client.ios.IOSDriver;
import io.appium.java_client.ios.options.XCUITestOptions;
import io.cucumber.java.After;
import io.cucumber.java.Before;
import org.openqa.selenium.By;
import org.openqa.selenium.NoSuchElementException;
import org.openqa.selenium.OutputType;
import org.openqa.selenium.WebElement;
import org.openqa.selenium.remote.RemoteWebElement;
import org.openqa.selenium.support.ui.FluentWait;

import java.io.IOException;
import java.net.URI;
import java.net.URL;
import java.net.http.HttpClient;
import java.net.http.HttpRequest;
import java.net.http.HttpResponse;
import java.nio.charset.StandardCharsets;
import java.nio.file.Files;
import java.nio.file.Path;
import java.time.Duration;
import java.util.ArrayList;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Map;
import java.util.concurrent.TimeUnit;

public class AppiumWorld {

    public static final String PLATFORM_IOS = "ios";
    public static final String PLATFORM_ANDROID = "android";

    private static final int BACKDOOR_PORT = 9099;
    private static final Duration BACKDOOR_READY_TIMEOUT = Duration.ofSeconds(15);
    private static final Duration NOTIFICATION_FIND_TIMEOUT = Duration.ofSeconds(4);
    private static final int MAX_LIST_SCROLLS = 6;

    private static final int MAX_LOGIN_ATTEMPTS = 2;
    private static final Duration LOGIN_TIMEOUT = Duration.ofSeconds(25);

    private static final boolean LOGIN_VIA_SCREEN = Boolean.getBoolean("appium.login.via-screen");

    private final String platform;
    private final String androidAppPackage;

    private final String appiumServerUrl;
    private final String udid;
    private final String bundleId;
    private final String appPath;

    private final BackendChannel backend = new BackendChannel();

    private final Map<String, BackendChannel.CreatedStaff> staffByName = new LinkedHashMap<>();

    private Path lastPushPayloadFile;
    private String lastPushTitle;

    private BackendChannel.CreatedStaff loggedInStaff;

    private static volatile AppiumDriver driver;
    private static volatile boolean shutdownHookRegistered;

    public AppiumWorld() {
        this.platform = System.getProperty("appium.platform", PLATFORM_IOS);
        this.androidAppPackage = System.getProperty("appium.android.app-package", "com.athena.tms.app");
        this.appiumServerUrl = System.getProperty("appium.server.url", "http://127.0.0.1:4723");
        this.udid = System.getProperty("appium.ios.udid", "79F32D5C-7A71-47D6-AA8D-8142E68CFF48");
        this.bundleId = System.getProperty("appium.ios.bundle-id", "com.athena.tms.tmsStaffApp");
        this.appPath = System.getProperty("appium.ios.app-path", "");
    }

    @Before(order = 0)
    public void before() {
        start();
        ensureSessionAlive();
        resetAppState();
    }

    private void ensureSessionAlive() {
        try {
            driver().executeScript("mobile: activeAppInfo");
        } catch (RuntimeException e) {
            AppiumDriver dead = driver;
            driver = null;
            if (dead != null) {
                try {
                    dead.quit();
                } catch (Exception ignored) {
                }
            }
            start();
        }
    }

    @After(order = 0)
    public void after() {
        backend.resetBackendClock();
        postBackdoorJson("/clock", "{\"isoTime\":null}");
    }

    public synchronized void start() {
        if (driver != null) {
            return;
        }
        if (PLATFORM_ANDROID.equals(platform)) {
            throw new UnsupportedOperationException(
                    "AppiumWorld.start()：Android（UiAutomator2）driver 本輪未實作，F3 只做 iOS。");
        }

        XCUITestOptions options = new XCUITestOptions();
        options.setPlatformName("iOS");
        options.setUdid(udid);
        options.setBundleId(bundleId);
        options.setNoReset(true);
        options.setNewCommandTimeout(Duration.ofSeconds(180));
        // headless 環境下 simctl privacy grant notifications 會因 TCC 建檔失敗而授不了權，
        // 所以交給 WDA 自動按掉系統彈窗。
        options.setAutoAcceptAlerts(true);
        if (!appPath.isBlank()) {
            options.setApp(appPath);
        }

        try {
            driver = new IOSDriver(new URL(appiumServerUrl), options);
        } catch (Exception e) {
            throw new IllegalStateException(
                    "AppiumWorld.start()：連不上 Appium server（" + appiumServerUrl + "）或建立 session 失敗。"
                            + "先確認 appium 有在跑、simulator 已 boot、App 已用 TEST_BACKDOOR=true 建置並安裝。",
                    e);
        }
        registerShutdownHook();
    }

    private static synchronized void registerShutdownHook() {
        if (shutdownHookRegistered) {
            return;
        }
        shutdownHookRegistered = true;
        Runtime.getRuntime().addShutdownHook(new Thread(() -> {
            AppiumDriver d = driver;
            if (d != null) {
                try {
                    d.quit();
                } catch (Exception ignored) {
                }
            }
        }));
    }

    public AppiumDriver driver() {
        if (driver == null) {
            throw new IllegalStateException("AppiumWorld 尚未 start()，沒有可用的 driver");
        }
        return driver;
    }

    private void resetAppState() {
        staffByName.clear();
        lastPushPayloadFile = null;
        lastPushTitle = null;
        loggedInStaff = null;
        resetAppInPlaceOrRelaunch();
        backend.resetBusinessData();
        backend.resetBackendClock();
    }

    /**
     * 每個場景要從「App 剛開、停在登入頁」開場。重開 App 每場景要四秒多，所以平常改由測試後門
     * 清掉行程內狀態並回到登入頁；後門叫不到時代表 App 已經不在前景或掛了，才退回真的重開。
     * 這一步要排在清後端資料之前，否則前一個場景畫面上還沒送完的請求會寫進剛清好的資料。
     */
    private void resetAppInPlaceOrRelaunch() {
        if (!resetAppInPlace()) {
            relaunchApp();
        }
    }

    private boolean resetAppInPlace() {
        try {
            driver().executeScript("mobile: activateApp", Map.of("bundleId", bundleId));
            sendOnce("/reset", "{}");
            return true;
        } catch (IOException | RuntimeException e) {
            return false;
        } catch (InterruptedException e) {
            Thread.currentThread().interrupt();
            throw new IllegalStateException("重置 App 狀態時被中斷", e);
        }
    }

    private void relaunchApp() {
        runSimctl("terminate", udid, bundleId);
        runSimctlRequired("launch", udid, bundleId);
        waitForBackdoorReady();
    }

    private void waitForBackdoorReady() {
        long deadline = System.nanoTime() + BACKDOOR_READY_TIMEOUT.toNanos();
        IOException lastError = null;
        while (System.nanoTime() < deadline) {
            try {
                httpGet("/state");
                return;
            } catch (IOException e) {
                lastError = e;
                sleep(300);
            } catch (InterruptedException e) {
                Thread.currentThread().interrupt();
                throw new IllegalStateException("等待測試後門就緒時被中斷", e);
            }
        }
        throw new IllegalStateException(
                "等測試後門（127.0.0.1:" + BACKDOOR_PORT + "）就緒逾時——App 是否真的用 "
                        + "--dart-define=TEST_BACKDOOR=true 建置？", lastError);
    }

    public BackendChannel backend() {
        return backend;
    }

    /**
     * 只在「登入是前置條件」時呼叫：要驗證登入畫面本身的場景走自己的畫面操作步驟，不經過這裡。
     * 平常用後端登入 API 拿到的 session 經測試後門交給 App，省掉逐格打字；
     * 帳號需要強制改密碼時，真實登入會先進改密畫面而不是首頁，所以仍走畫面。
     */
    public void ensureLoggedInAs(BackendChannel.CreatedStaff staff) {
        if (loggedInStaff != null) {
            if (!loggedInStaff.id().equals(staff.id())) {
                throw new IllegalStateException("App 已以「" + loggedInStaff.name()
                        + "」登入，情境中途不支援換成「" + staff.name() + "」");
            }
            return;
        }
        postBackdoorJson("/remembered-account", "{\"employee\":null}");
        JsonNode session = LOGIN_VIA_SCREEN ? null : backend.loginResponse(staff);
        if (session == null || session.path("mustChangePassword").asBoolean()) {
            loginThroughScreen(staff);
        } else {
            postBackdoorJson("/session", session.toString());
            waitForTestId(landingScreenId(staff), LOGIN_TIMEOUT);
        }
        loggedInStaff = staff;
    }

    private void loginThroughScreen(BackendChannel.CreatedStaff staff) {
        Duration timeout = LOGIN_TIMEOUT;
        String landing = landingScreenId(staff);
        typeInto("login.shared-device.staff-id-field", timeout, staff.loginId());
        typeInto("login.password-field", timeout, staff.password());
        for (int attempt = 1; attempt <= MAX_LOGIN_ATTEMPTS; attempt++) {
            dismissForgotPasswordAlert();
            tapWhenEnabled("login.submit-button", timeout);
            if (waitForTestIdQuietly(landing, timeout) != null) {
                return;
            }
            if (driver().findElements(byTestId("login.submit-button")).isEmpty()) {
                break;
            }
        }
        waitForTestId(landing, timeout);
    }

    private void dismissForgotPasswordAlert() {
        if (driver().findElements(byTestId("login.forgot-password-alert")).isEmpty()) {
            return;
        }
        for (WebElement dismiss
                : driver().findElements(byTestId("login.forgot-password-alert.dismiss-button"))) {
            dismiss.click();
        }
    }

    private static String landingScreenId(BackendChannel.CreatedStaff staff) {
        if ("manager".equals(staff.role())) {
            return "manager.home";
        }
        return "engineering".equals(staff.dept()) ? "engHome.screen" : "home.screen";
    }

    public void ensureOnPool(BackendChannel.CreatedStaff staff) {
        ensureLoggedInAs(staff);
        Duration timeout = Duration.ofSeconds(10);
        if (!driver().findElements(byTestId("pool.screen")).isEmpty()) {
            return;
        }
        waitForTestId("home.screen", timeout);
        waitForLabelContaining("待認領", timeout).click();
        waitForTestId("pool.screen", timeout);
    }

    public BackendChannel.CreatedStaff loggedInStaff() {
        if (loggedInStaff == null) {
            throw new IllegalStateException("App 尚未登入——場景是否漏了打開畫面的 When／Given？");
        }
        return loggedInStaff;
    }

    public List<String> findTestIdsWithPrefix(String prefix) {
        if (PLATFORM_ANDROID.equals(platform)) {
            throw new UnsupportedOperationException(
                    "findTestIdsWithPrefix()：Android 的 resource-id 前綴掃描本輪未實作。");
        }
        java.util.LinkedHashSet<String> collected = new java.util.LinkedHashSet<>(visibleTestIdsWithPrefix(prefix));
        int scrolled = 0;
        while (scrolled < MAX_LIST_SCROLLS) {
            if (!scrollList("down")) {
                break;
            }
            scrolled++;
            int before = collected.size();
            collected.addAll(visibleTestIdsWithPrefix(prefix));
            if (collected.size() == before) {
                break;
            }
        }
        for (int i = 0; i < scrolled; i++) {
            scrollList("up");
        }
        return List.copyOf(collected);
    }

    private List<String> visibleTestIdsWithPrefix(String prefix) {
        // XCUITest 的 name 屬性就是 accessibilityIdentifier。
        By locator = AppiumBy.iOSNsPredicateString("name BEGINSWITH " + nsPredicateString(prefix));
        List<WebElement> found = driver().findElements(locator);
        List<Map.Entry<Integer, String>> rows = new ArrayList<>();
        for (WebElement e : found) {
            try {
                org.openqa.selenium.Rectangle rect = e.getRect();
                String name = e.getAttribute("name");
                // XCUITest 把捲出可視範圍的 cell 回報成原點上的 0×0 矩形。
                if (rect.getHeight() > 0 && name != null) {
                    rows.add(Map.entry(rect.getY(), name));
                }
            } catch (RuntimeException ignored) {
            }
        }
        rows.sort(java.util.Comparator.comparingInt(Map.Entry::getKey));
        return rows.stream().map(Map.Entry::getValue).toList();
    }

    private boolean scrollList(String direction) {
        List<WebElement> scrollViews = driver().findElements(By.className("XCUIElementTypeScrollView"));
        if (scrollViews.isEmpty()) {
            return false;
        }
        try {
            driver().executeScript("mobile: scroll", Map.of(
                    "element", ((RemoteWebElement) scrollViews.get(0)).getId(),
                    "direction", direction));
            return true;
        } catch (RuntimeException e) {
            return false;
        }
    }

    public BackendChannel.CreatedStaff staff(String name) {
        BackendChannel.CreatedStaff staff = staffByName.get(name);
        if (staff == null) {
            throw new IllegalStateException(
                    "員工「" + name + "」尚未建立——場景是否漏了背景句「飯店有以下員工」？");
        }
        return staff;
    }

    public void seedStaff(String name, String deptChinese, String roleChinese, Integer floor,
                          String shiftEndHhmm, String stateChinese) {
        staffByName.computeIfAbsent(name, n -> {
            String stateCode = stateChinese == null ? "active" : BackendChannel.staffState(stateChinese);
            boolean managerDept = "主管".equals(deptChinese) || "值班經理".equals(deptChinese);
            if (managerDept) {
                return backend.createManagerLikeStaff(n, BackendChannel.role(deptChinese), stateCode);
            }
            String deptCode = BackendChannel.dept(deptChinese);
            String roleCode = "主管".equals(roleChinese) ? BackendChannel.role("主管") : deptCode;
            BackendChannel.CreatedStaff created = backend.createStaff(n, roleCode, deptCode, stateCode);
            if (floor != null) {
                if (shiftEndHhmm != null) {
                    backend.assignPlanRoom(created.id(), floor, shiftEndHhmm);
                } else {
                    backend.assignPlanRoom(created.id(), floor);
                }
            }
            return created;
        });
    }

    public void setStaffCredentials(String name, String loginId, String password) {
        BackendChannel.CreatedStaff old = staff(name);
        backend.setCredentials(old.id(), loginId, password);
        staffByName.put(name, new BackendChannel.CreatedStaff(
                old.id(), old.name(), loginId, password, old.role(), old.dept()));
    }

    public void ensurePoolTask(String roomNo, String content) {
        long tenantId = backend.ensureTenant();
        List<Map<String, Object>> existing = backend.queryRows(
                """
                SELECT t.id FROM tasks t JOIN rooms r ON r.tenant_id = t.tenant_id AND r.id = t.room_id
                WHERE t.tenant_id = ? AND r.room_no = ? AND t.state = 'pool'
                """, tenantId, roomNo);
        if (!existing.isEmpty()) {
            return;
        }
        backend.createTask(roomNo, content, "other", "housekeeping", null, "pool", null, null, null);
    }

    public void postBackdoorJson(String path, String json) {
        try {
            IOException lastError = null;
            for (int attempt = 1; attempt <= 2; attempt++) {
                try {
                    sendOnce(path, json);
                    return;
                } catch (IOException e) {
                    lastError = e;
                }
            }
            throw lastError;
        } catch (IOException e) {
            throw new IllegalStateException("呼叫測試後門 " + path + " 失敗", e);
        } catch (InterruptedException e) {
            Thread.currentThread().interrupt();
            throw new IllegalStateException("呼叫測試後門 " + path + " 時被中斷", e);
        }
    }

    private void sendOnce(String path, String json) throws IOException, InterruptedException {
        HttpRequest request = HttpRequest.newBuilder()
                .uri(URI.create("http://127.0.0.1:" + BACKDOOR_PORT + path))
                .header("Content-Type", "application/json")
                .POST(HttpRequest.BodyPublishers.ofString(json, StandardCharsets.UTF_8))
                .timeout(Duration.ofSeconds(5))
                .build();
        // JDK HttpClient 預設對 http:// 帶 h2c 升級標頭，Dart HttpServer 收到會回 200 卻丟掉
        // request body，所以鎖 HTTP/1.1。
        HttpResponse<Void> response = HttpClient.newBuilder()
                .version(HttpClient.Version.HTTP_1_1)
                .build()
                .send(request, HttpResponse.BodyHandlers.discarding());
        if (response.statusCode() != 200) {
            throw new IOException("POST " + path + " -> HTTP " + response.statusCode());
        }
    }

    private String httpGet(String path) throws IOException, InterruptedException {
        HttpRequest request = HttpRequest.newBuilder()
                .uri(URI.create("http://127.0.0.1:" + BACKDOOR_PORT + path))
                .GET()
                .timeout(Duration.ofSeconds(5))
                .build();
        HttpResponse<String> response = HttpClient.newBuilder()
                .version(HttpClient.Version.HTTP_1_1)
                .build()
                .send(request, HttpResponse.BodyHandlers.ofString(StandardCharsets.UTF_8));
        if (response.statusCode() != 200) {
            throw new IOException("GET " + path + " -> HTTP " + response.statusCode());
        }
        return response.body();
    }

    public void sendPush(String title, String body, String dest, String room, String taskId, String highlight) {
        sendPush(title, body, dest, room, taskId, highlight, null, null);
    }

    public void sendPush(String title, String body, String dest, String room, String taskId,
                         String highlight, String dept, String highlightTaskId) {
        backgroundApp();

        StringBuilder json = new StringBuilder();
        json.append("{\"aps\":{\"alert\":{\"title\":").append(jsonString(title))
                .append(",\"body\":").append(jsonString(body == null ? "" : body))
                .append("},\"sound\":\"default\"}");
        json.append(",\"dest\":").append(jsonString(dest));
        if (room != null) {
            json.append(",\"room\":").append(jsonString(room));
        }
        if (taskId != null) {
            json.append(",\"taskId\":").append(jsonString(taskId));
        }
        if (highlight != null) {
            json.append(",\"highlight\":").append(jsonString(highlight));
        }
        if (dept != null) {
            json.append(",\"dept\":").append(jsonString(dept));
        }
        if (highlightTaskId != null) {
            json.append(",\"highlightTaskId\":").append(jsonString(highlightTaskId));
        }
        json.append('}');

        try {
            Path file = Files.createTempFile("tms-push-", ".json");
            Files.writeString(file, json.toString(), StandardCharsets.UTF_8);
            lastPushPayloadFile = file;
            lastPushTitle = title;
            runSimctlRequired("push", udid, bundleId, file.toAbsolutePath().toString());
        } catch (IOException e) {
            throw new IllegalStateException("寫推播 payload 暫存檔失敗", e);
        }
    }

    public void backgroundApp() {
        driver().executeScript("mobile: pressButton", Map.of("name", "home"));
    }

    public void tapPushNotification() {
        if (lastPushPayloadFile == null) {
            throw new IllegalStateException("tapPushNotification() 之前沒有呼叫過 sendPush()");
        }
        if (tryTapNotificationBanner()) {
            return;
        }
        runSimctlRequired("push", udid, bundleId, lastPushPayloadFile.toAbsolutePath().toString());
        if (tryTapNotificationBanner()) {
            return;
        }
        // iOS 的通知橫幅幾秒就自動收起，同一則通知仍留在通知中心。
        if (tryTapNotificationCenter()) {
            return;
        }
        throw new IllegalStateException(
                "點開推播失敗：橫幅（NotificationShortLookView，標題含 \"" + lastPushTitle + "\"）"
                        + "兩次都沒抓到，下拉通知中心備援也找不到這則通知。"
                        + "可能原因：通知授權沒生效、或 payload 沒送達。");
    }

    private boolean tryTapNotificationCenter() {
        try {
            AppiumDriver d = driver();
            d.executeScript("mobile: dragFromToForDuration", Map.of(
                    "duration", 0.4, "fromX", 200, "fromY", 2, "toX", 200, "toY", 550));
            By locator = AppiumBy.iOSNsPredicateString(
                    "label CONTAINS " + nsPredicateString(lastPushTitle));
            FluentWait<AppiumDriver> wait = new FluentWait<>(d)
                    .withTimeout(Duration.ofSeconds(6))
                    .pollingEvery(Duration.ofMillis(250))
                    .ignoring(NoSuchElementException.class);
            WebElement cell = wait.until(x -> x.findElement(locator));
            cell.click();
            return true;
        } catch (RuntimeException e) {
            return false;
        }
    }

    private boolean tryTapNotificationBanner() {
        By locator = AppiumBy.iOSNsPredicateString(
                "name == \"NotificationShortLookView\" AND label CONTAINS " + nsPredicateString(lastPushTitle));
        try {
            FluentWait<AppiumDriver> wait = new FluentWait<>(driver())
                    .withTimeout(NOTIFICATION_FIND_TIMEOUT)
                    .pollingEvery(Duration.ofMillis(200))
                    .ignoring(NoSuchElementException.class);
            WebElement banner = wait.until(d -> d.findElement(locator));
            banner.click();
            return true;
        } catch (RuntimeException e) {
            return false;
        }
    }

    public WebElement waitForTestId(String id, Duration timeout) {
        try {
            FluentWait<AppiumDriver> wait = new FluentWait<>(driver())
                    .withTimeout(timeout)
                    .pollingEvery(Duration.ofMillis(200))
                    .ignoring(NoSuchElementException.class);
            return wait.until(d -> d.findElement(byTestId(id)));
        } catch (RuntimeException notOnThisScreenful) {
            WebElement afterScrolling = scrollUntilVisible(id);
            if (afterScrolling != null) {
                return afterScrolling;
            }
            return failWithPageSource(id, timeout, notOnThisScreenful);
        }
    }

    private WebElement waitForTestIdQuietly(String id, Duration timeout) {
        long deadline = System.nanoTime() + timeout.toNanos();
        while (System.nanoTime() < deadline) {
            List<WebElement> found = driver().findElements(byTestId(id));
            if (!found.isEmpty()) {
                return found.get(0);
            }
            sleep(200);
        }
        return null;
    }

    /** Flutter 不會替還沒捲進畫面的清單項目建立 semantics 節點，要捲到它出現才定位得到。 */
    private WebElement scrollUntilVisible(String id) {
        for (int i = 0; i < MAX_LIST_SCROLLS; i++) {
            if (!scrollList("down")) {
                return null;
            }
            List<WebElement> found = driver().findElements(byTestId(id));
            if (!found.isEmpty()) {
                return found.get(0);
            }
        }
        return null;
    }

    private WebElement failWithPageSource(String id, Duration timeout, RuntimeException cause) {
        String dump = dumpPageSourceTagged("missing-" + id);
        // XCUITest 的元素樹不含鍵盤、系統對話框這些系統層元素，被它們蓋住時只有截圖看得出來。
        String shot = dumpScreenshotTagged("missing-" + id);
        throw new AssertionError(
                "等不到畫面元素 " + id + "（逾時 " + timeout.getSeconds() + "s，含往下捲動尋找）；元素樹 "
                        + dump + "；截圖 " + shot,
                cause);
    }

    private String dumpScreenshotTagged(String tag) {
        String path = "/tmp/tms-app-bdd-" + tag + "-" + System.currentTimeMillis() + ".png";
        try {
            Files.write(Path.of(path), driver().getScreenshotAs(OutputType.BYTES));
            return path;
        } catch (Exception e) {
            return "（存檔失敗：" + e.getMessage() + "）";
        }
    }

    public void typeInto(String testId, Duration timeout, String text) {
        withStaleRetry(testId, timeout, field -> {
            field.click();
            if (text.chars().allMatch(c -> c < 128)) {
                field.sendKeys(text);
                return;
            }
            // WDA 的 typeText 逐字敲軟體鍵盤，英文鍵盤敲不出非 ASCII 字元而且不報錯，所以改用剪貼簿貼上。
            ((IOSDriver) driver()).setClipboardText(text);
            String elementId = ((RemoteWebElement) field).getId();
            driver().executeScript("mobile: touchAndHold",
                    Map.of("element", elementId, "elementId", elementId, "duration", 1.0));
            By pasteItem = AppiumBy.iOSNsPredicateString("label == 'Paste' OR label == '貼上'");
            FluentWait<AppiumDriver> wait = new FluentWait<>(driver())
                    .withTimeout(Duration.ofSeconds(4))
                    .pollingEvery(Duration.ofMillis(200))
                    .ignoring(NoSuchElementException.class);
            try {
                wait.until(d -> d.findElement(pasteItem)).click();
            } catch (RuntimeException e) {
                dumpPageSource("/tmp/tms-app-bdd-paste-menu-missing.xml");
                throw e;
            }
        });
    }

    public String dumpPageSourceTagged(String tag) {
        String path = "/tmp/tms-app-bdd-" + tag + "-" + System.currentTimeMillis() + ".xml";
        dumpPageSource(path);
        return path;
    }

    private void dumpPageSource(String path) {
        try {
            Files.writeString(Path.of(path), driver().getPageSource(), StandardCharsets.UTF_8);
        } catch (Exception ignored) {
        }
    }

    public String waitForLabelOf(String id, String expected, Duration timeout) {
        long deadline = System.nanoTime() + timeout.toNanos();
        String actual = null;
        while (System.nanoTime() < deadline) {
            try {
                actual = driver().findElement(byTestId(id)).getAttribute("label");
            } catch (RuntimeException e) {
                actual = null;
            }
            if (expected.equals(actual)) {
                return actual;
            }
            sleep(200);
        }
        dumpPageSource("/tmp/tms-app-bdd-label-mismatch.xml");
        return actual;
    }

    public void tapWhenEnabled(String testId, Duration timeout) {
        withStaleRetry(testId, timeout, element -> {
            long deadline = System.nanoTime() + timeout.toNanos();
            // XCUITest 的 sendKeys 會在 Flutter 處理完最後一個字之前返回，這時送出鈕可能還是禁用。
            while (!element.isEnabled() && System.nanoTime() < deadline) {
                sleep(150);
            }
            waitForSettledLayoutAfterTyping(element);
            element.click();
        });
    }

    /** iOS 的密碼自動填入列會在鍵盤出現之後才長出來，把貼著鍵盤的置底列再往上推一次。 */
    private void waitForSettledLayoutAfterTyping(WebElement element) {
        By keyboard = AppiumBy.className("XCUIElementTypeKeyboard");
        long deadline = System.nanoTime() + Duration.ofSeconds(3).toNanos();
        String last = layoutSignature(element, keyboard);
        int stableReads = 0;
        while (stableReads < 3 && System.nanoTime() < deadline) {
            sleep(200);
            String now = layoutSignature(element, keyboard);
            stableReads = now.equals(last) ? stableReads + 1 : 0;
            last = now;
        }
    }

    private String layoutSignature(WebElement element, By keyboard) {
        StringBuilder signature = new StringBuilder(element.getRect().toString());
        for (WebElement shown : driver().findElements(keyboard)) {
            signature.append('|').append(shown.getRect());
        }
        return signature.toString();
    }

    /** Flutter 在轉場或 rebuild 時會重發 semantics 節點，先前拿到的 element handle 會失效。 */
    private void withStaleRetry(String testId, Duration timeout, java.util.function.Consumer<WebElement> action) {
        try {
            action.accept(waitForTestId(testId, timeout));
        } catch (org.openqa.selenium.StaleElementReferenceException e) {
            action.accept(waitForTestId(testId, timeout));
        }
    }

    public WebElement waitForLabelContaining(String text, Duration timeout) {
        By locator = AppiumBy.iOSNsPredicateString("label CONTAINS " + nsPredicateString(text));
        try {
            FluentWait<AppiumDriver> wait = new FluentWait<>(driver())
                    .withTimeout(timeout)
                    .pollingEvery(Duration.ofMillis(200))
                    .ignoring(NoSuchElementException.class);
            return wait.until(d -> d.findElement(locator));
        } catch (RuntimeException e) {
            throw new AssertionError("等不到含文字「" + text + "」的畫面元素（逾時 " + timeout.getSeconds() + "s）", e);
        }
    }

    public By byTestId(String id) {
        if (PLATFORM_ANDROID.equals(platform)) {
            // Flutter 的 Semantics(identifier:) 在 Android 映射成 resource-id，不能用 accessibilityId() 比對。
            return AppiumBy.id(androidAppPackage + ":id/" + id);
        }
        return AppiumBy.accessibilityId(id);
    }

    static String jsonString(String s) {
        StringBuilder sb = new StringBuilder("\"");
        for (int i = 0; i < s.length(); i++) {
            char c = s.charAt(i);
            switch (c) {
                case '"' -> sb.append("\\\"");
                case '\\' -> sb.append("\\\\");
                case '\n' -> sb.append("\\n");
                case '\r' -> sb.append("\\r");
                case '\t' -> sb.append("\\t");
                default -> sb.append(c);
            }
        }
        return sb.append('"').toString();
    }

    private static String nsPredicateString(String s) {
        String escaped = s.replace("\\", "\\\\").replace("'", "\\'");
        return "'" + escaped + "'";
    }

    private static void sleep(long millis) {
        try {
            Thread.sleep(millis);
        } catch (InterruptedException e) {
            Thread.currentThread().interrupt();
        }
    }

    public void writeLocalPreference(String key, String value) {
        // shared_preferences 在 iOS 存進 NSUserDefaults，鍵名固定加上 flutter. 前綴。
        runSimctlRequired("spawn", udid, "defaults", "write", preferencesDomain(), "flutter." + key, "-string", value);
    }

    private String preferencesDomain() {
        try {
            Process process = new ProcessBuilder(buildSimctlCommand("get_app_container", udid, bundleId, "data"))
                    .start();
            String container = new String(process.getInputStream().readAllBytes(), StandardCharsets.UTF_8).trim();
            boolean finished = process.waitFor(30, TimeUnit.SECONDS);
            if (!finished) {
                process.destroyForcibly();
                throw new IllegalStateException("查 App 資料容器逾時：" + bundleId);
            }
            if (process.exitValue() != 0 || container.isEmpty()) {
                throw new IllegalStateException("查不到 App 資料容器：" + bundleId + "，exit=" + process.exitValue());
            }
            // defaults 只給 bundle id 時讀寫的是模擬器使用者層的 plist，不是 App 容器裡那一份，
            // 所以要給容器內的完整路徑（不含 .plist）。
            return container + "/Library/Preferences/" + bundleId;
        } catch (IOException e) {
            throw new IllegalStateException("查 App 資料容器失敗：" + bundleId, e);
        } catch (InterruptedException e) {
            Thread.currentThread().interrupt();
            throw new IllegalStateException("查 App 資料容器時被中斷：" + bundleId, e);
        }
    }

    public String readLocalPreference(String key) {
        try {
            Process process = new ProcessBuilder(buildSimctlCommand(
                    "spawn", udid, "defaults", "read", preferencesDomain(), "flutter." + key))
                    .redirectErrorStream(true)
                    .start();
            String output = new String(process.getInputStream().readAllBytes(), StandardCharsets.UTF_8).trim();
            boolean finished = process.waitFor(30, TimeUnit.SECONDS);
            if (!finished) {
                process.destroyForcibly();
                throw new IllegalStateException("讀本機偏好設定逾時：" + key);
            }
            return process.exitValue() == 0 ? output : null;
        } catch (IOException e) {
            throw new IllegalStateException("讀本機偏好設定失敗：" + key, e);
        } catch (InterruptedException e) {
            Thread.currentThread().interrupt();
            throw new IllegalStateException("讀本機偏好設定時被中斷：" + key, e);
        }
    }

    public void restartApp() {
        relaunchApp();
        loggedInStaff = null;
    }

    private void runSimctl(String... args) {
        try {
            runProcess(buildSimctlCommand(args));
        } catch (IOException | InterruptedException e) {
        }
    }

    private void runSimctlRequired(String... args) {
        try {
            int exit = runProcess(buildSimctlCommand(args));
            if (exit != 0) {
                throw new IllegalStateException("xcrun simctl " + String.join(" ", args) + " 失敗，exit=" + exit);
            }
        } catch (IOException | InterruptedException e) {
            throw new IllegalStateException("執行 xcrun simctl " + String.join(" ", args) + " 失敗", e);
        }
    }

    private List<String> buildSimctlCommand(String... args) {
        List<String> command = new ArrayList<>();
        command.add("xcrun");
        command.add("simctl");
        for (String a : args) {
            command.add(a);
        }
        return command;
    }

    private int runProcess(List<String> command) throws IOException, InterruptedException {
        Process process = new ProcessBuilder(command)
                .redirectErrorStream(true)
                .start();
        // 不把 stdout 讀掉，pipe 塞滿時子程序會卡住。
        process.getInputStream().readAllBytes();
        boolean finished = process.waitFor(30, TimeUnit.SECONDS);
        if (!finished) {
            process.destroyForcibly();
            throw new IllegalStateException("命令逾時：" + String.join(" ", command));
        }
        return process.exitValue();
    }
}
