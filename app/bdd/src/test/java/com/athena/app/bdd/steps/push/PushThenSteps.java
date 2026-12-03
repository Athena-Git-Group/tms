package com.athena.app.bdd.steps.push;

import com.athena.app.bdd.AppiumWorld;
import com.athena.bddsupport.BackendChannel;
import com.athena.app.bdd.steps.common.CommonGivenSteps;
import com.athena.app.bdd.steps.manager.ManagerHomeWait;
import io.cucumber.java.zh_tw.那麼;
import org.openqa.selenium.WebElement;

import java.time.Duration;
import java.util.List;
import java.util.Map;
import java.util.regex.Matcher;
import java.util.regex.Pattern;

public class PushThenSteps {

    private static final Duration SCREEN_TIMEOUT = Duration.ofSeconds(20);

    private static final Pattern POOL_HIGHLIGHTED = Pattern.compile("^待認領，(\\d+) 標亮$");
    private static final Pattern TASK_SCREEN = Pattern.compile("^(\\d+) 的任務頁$");
    private static final Pattern TICKET_DETAIL = Pattern.compile("^(W-\\d+) 的工務單詳情$");
    private static final Pattern HOME = Pattern.compile("^首頁$");
    private static final Pattern POOL_PLAIN = Pattern.compile("^待認領$");
    private static final Pattern DEPT_POOL_HIGHLIGHTED =
            Pattern.compile("^待認領，部門為(房務|工務)，(\\S+) 標亮$");

    private static final Map<String, String> HOME_SHELL = Map.of(
            "房務首頁", "home.screen",
            "工務首頁", "engHome.screen",
            "主管首頁", "manager.home");

    private final AppiumWorld world;

    public PushThenSteps(AppiumWorld world) {
        this.world = world;
    }

    @那麼("App 停在 {string}")
    public void appStaysOn(String screenDescription) {
        Matcher highlightedMatcher = POOL_HIGHLIGHTED.matcher(screenDescription);
        Matcher taskMatcher = TASK_SCREEN.matcher(screenDescription);
        Matcher ticketMatcher = TICKET_DETAIL.matcher(screenDescription);
        Matcher deptPoolMatcher = DEPT_POOL_HIGHLIGHTED.matcher(screenDescription);

        if (deptPoolMatcher.matches()) {
            String dept = BackendChannel.dept(deptPoolMatcher.group(1));
            String key = deptPoolMatcher.group(2);
            world.waitForTestId("pool.screen", SCREEN_TIMEOUT);
            WebElement side = world.waitForTestId("pool.dept-switch." + dept, SCREEN_TIMEOUT);
            if (!side.isSelected()) {
                throw new AssertionError("待認領的部門切換應停在 " + dept + "，pool.dept-switch." + dept + " 不是選中狀態");
            }
            String cardId = "engineering".equals(dept) ? "engPool.item." + key + ".card" : "pool.card." + key;
            world.waitForTestId(cardId + "--highlighted", SCREEN_TIMEOUT);
            String local = world.readLocalPreference(CommonGivenSteps.POOL_DEPT_PREFERENCE_KEY);
            if (!dept.equals(local)) {
                throw new AssertionError("App 本機的待認領部門選擇應為 " + dept + "，實際「" + local + "」");
            }
        } else if (HOME_SHELL.containsKey(screenDescription)) {
            assertHomeShell(screenDescription);
        } else if (highlightedMatcher.matches()) {
            String room = highlightedMatcher.group(1);
            world.waitForTestId("pool.screen", SCREEN_TIMEOUT);
            world.waitForTestId("pool.card." + room + "--highlighted", SCREEN_TIMEOUT);
        } else if (taskMatcher.matches()) {
            String room = taskMatcher.group(1);
            world.waitForTestId("task.screen", SCREEN_TIMEOUT);
            world.waitForTestId("task.nav." + room, SCREEN_TIMEOUT);
        } else if (ticketMatcher.matches()) {
            String ticketNo = ticketMatcher.group(1);
            world.waitForTestId("ticket.screen", SCREEN_TIMEOUT);
            String roomNo = roomNoOf(ticketNo);
            String onScreen = world.waitForLabelOf("ticket.hero.where", roomNo, SCREEN_TIMEOUT);
            if (!roomNo.equals(onScreen)) {
                throw new AssertionError("預期停在 " + ticketNo + " 的工務單詳情頁（房號 "
                        + roomNo + "），但標題區的地點讀到「" + onScreen + "」");
            }
            List<WebElement> taskScreens = world.driver().findElements(world.byTestId("task.screen"));
            if (!taskScreens.isEmpty()) {
                throw new AssertionError("預期停在 " + ticketNo
                        + " 的工務單詳情頁，但畫面上同時找得到任務頁（task.screen）");
            }
        } else if (HOME.matcher(screenDescription).matches()) {
            world.waitForTestId("home.screen", SCREEN_TIMEOUT);
        } else if (POOL_PLAIN.matcher(screenDescription).matches()) {
            world.waitForTestId("pool.screen", SCREEN_TIMEOUT);
        } else {
            throw new IllegalArgumentException("認不得的畫面字串：「" + screenDescription + "」");
        }
    }

    private void assertHomeShell(String homeChinese) {
        var staff = world.loggedInStaff();
        String expectedHome = "manager".equals(staff.role()) ? "主管首頁"
                : "engineering".equals(staff.dept()) ? "工務首頁" : "房務首頁";
        if (!expectedHome.equals(homeChinese)) {
            throw new AssertionError("登入者「" + staff.name() + "」的角色是 " + staff.role() + "、部門是 "
                    + staff.dept() + "，依分流應停在「" + expectedHome + "」，劇本卻寫「" + homeChinese + "」");
        }
        String shell = HOME_SHELL.get(homeChinese);
        world.waitForTestId(shell, SCREEN_TIMEOUT);
        switch (homeChinese) {
            case "主管首頁" -> ManagerHomeWait.awaitExactly(world, staff.name(), SCREEN_TIMEOUT);
            case "工務首頁" -> world.waitForTestId("engHome.progress.in-hand-count", SCREEN_TIMEOUT);
            default -> world.waitForTestId("home.progress.cleaned-ratio", SCREEN_TIMEOUT);
        }
        for (String other : HOME_SHELL.values()) {
            if (!other.equals(shell) && !world.driver().findElements(world.byTestId(other)).isEmpty()) {
                throw new AssertionError("停在「" + homeChinese + "」時不該同時找得到 " + other);
            }
        }
    }

    private String roomNoOf(String ticketNo) {
        List<Map<String, Object>> rows = world.backend().queryRows(
                """
                SELECT r.room_no FROM repair_tickets rt
                JOIN rooms r ON r.tenant_id = rt.tenant_id AND r.id = rt.room_id
                WHERE rt.tenant_id = ? AND rt.ticket_no = ?
                """, world.backend().ensureTenant(), ticketNo);
        if (rows.size() != 1) {
            throw new IllegalStateException("單號「" + ticketNo + "」在後端應恰有 1 張工務單，實際 "
                    + rows.size() + " 張");
        }
        return (String) rows.get(0).get("room_no");
    }
}
