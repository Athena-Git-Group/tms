package com.athena.app.bdd.steps.pool;

import com.athena.app.bdd.AppiumWorld;
import com.fasterxml.jackson.databind.JsonNode;
import io.cucumber.java.zh_tw.那麼;
import org.openqa.selenium.WebElement;

import java.time.Duration;
import java.util.ArrayList;
import java.util.List;

public class PoolThenSteps {

    private static final Duration SCREEN_TIMEOUT = Duration.ofSeconds(10);

    private final AppiumWorld world;

    public PoolThenSteps(AppiumWorld world) {
        this.world = world;
    }

    @那麼("待認領目前的部門為 {string}")
    public void poolCurrentDeptIs(String deptChinese) {
        String dept = PoolDept.deptKey(deptChinese);
        world.waitForTestId(PoolDept.DEPT_SWITCH_ID, SCREEN_TIMEOUT);
        WebElement side = world.waitForTestId(PoolDept.switchSideId(dept), SCREEN_TIMEOUT);
        boolean selectedAttribute = "true".equalsIgnoreCase(String.valueOf(side.getAttribute("selected")));
        boolean selectedModifier = !world.driver().findElements(
                world.byTestId(PoolDept.switchSideId(dept) + "--selected")).isEmpty();
        if (!selectedAttribute && !selectedModifier) {
            throw new AssertionError("部門切換沒有停在「" + deptChinese + "」：" + PoolDept.switchSideId(dept)
                    + " 的 selected=" + side.getAttribute("selected")
                    + "；元素樹 " + world.dumpPageSourceTagged("pool-dept"));
        }

        for (String chipId : deptChipIds(dept)) {
            world.waitForTestId(chipId, SCREEN_TIMEOUT);
        }
        String otherDept = PoolDept.ENGINEERING.equals(dept) ? PoolDept.HOUSEKEEPING : PoolDept.ENGINEERING;
        for (String chipId : deptChipIds(otherDept)) {
            assertAbsent(chipId);
        }

        List<String> backendOrder = new ArrayList<>();
        for (JsonNode item : world.backend().getJson("/pool?dept=" + dept, world.loggedInStaff()).path("items")) {
            backendOrder.add(PoolDept.itemKey(dept, item));
        }
        List<String> screenOrder = cardKeysOnScreen(dept);
        if (!backendOrder.equals(screenOrder)) {
            throw new AssertionError("畫面列表與後端 GET /pool?dept=" + dept + " 不一致：後端 "
                    + backendOrder + "，畫面 " + screenOrder);
        }

        String local = PoolDept.localSelection(world);
        if (!dept.equals(local)) {
            throw new AssertionError("App 本機的部門選擇應為 " + dept + "，實際 " + local);
        }
    }

    private static List<String> deptChipIds(String dept) {
        if (PoolDept.ENGINEERING.equals(dept)) {
            return List.of("engPool.category.all.chip", "engPool.category.urgent.chip",
                    "engPool.category.staff.chip", "engPool.category.desk.chip");
        }
        return List.of("pool.category.all.chip", "pool.category.amenity.chip",
                "pool.category.cleaning.chip", "pool.category.other.chip");
    }

    private void assertAbsent(String id) {
        if (!world.driver().findElements(world.byTestId(id)).isEmpty()) {
            throw new AssertionError("畫面上不應出現 " + id + "，實際找得到");
        }
    }

    private List<String> cardKeysOnScreen(String dept) {
        String prefix = PoolDept.cardPrefix(dept);
        List<String> keys = new ArrayList<>();
        for (String id : world.findTestIdsWithPrefix(prefix)) {
            String rest = id.substring(prefix.length());
            if (rest.contains("--")) {
                continue;
            }
            if (PoolDept.ENGINEERING.equals(dept) && rest.endsWith(".card")) {
                rest = rest.substring(0, rest.length() - ".card".length());
            }
            if (!rest.contains(".") && !keys.contains(rest)) {
                keys.add(rest);
            }
        }
        return keys;
    }
}
