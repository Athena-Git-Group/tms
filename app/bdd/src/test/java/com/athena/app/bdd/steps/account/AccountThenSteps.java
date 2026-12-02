package com.athena.app.bdd.steps.account;

import com.athena.app.bdd.AppiumWorld;
import com.athena.bddsupport.BackendChannel;
import com.athena.app.bdd.steps.manager.ManagerHomeWait;
import io.cucumber.java.zh_tw.那麼;

import java.time.Duration;
import java.util.Map;

public class AccountThenSteps {

    private static final Duration SCREEN_TIMEOUT = Duration.ofSeconds(6);

    private final AppiumWorld world;

    public AccountThenSteps(AppiumWorld world) {
        this.world = world;
    }

    @那麼("{string} 登入成功，進入 {string}")
    public void loginSucceeds(String staffName, String homeChinese) {
        BackendChannel.CreatedStaff staff = world.staff(staffName);
        String expectedHome = "manager".equals(staff.role()) ? "主管首頁"
                : "engineering".equals(staff.dept()) ? "工務首頁" : "房務首頁";
        if (!expectedHome.equals(homeChinese)) {
            throw new AssertionError("「" + staffName + "」的角色是 " + staff.role() + "、部門是 "
                    + staff.dept() + "，依分流應進「" + expectedHome + "」，劇本卻寫「" + homeChinese + "」");
        }
        switch (homeChinese) {
            case "房務首頁" -> {
                world.waitForTestId("home.screen", SCREEN_TIMEOUT);
                world.waitForTestId("home.progress.cleaned-ratio", SCREEN_TIMEOUT);
                assertAbsent("engHome.screen");
                assertAbsent("manager.home");
            }
            case "工務首頁" -> {
                world.waitForTestId("engHome.screen", SCREEN_TIMEOUT);
                world.waitForTestId("engHome.progress.in-hand-count", SCREEN_TIMEOUT);
                assertAbsent("home.screen");
                assertAbsent("manager.home");
            }
            case "主管首頁" -> {
                world.waitForTestId("manager.home", SCREEN_TIMEOUT);
                ManagerHomeWait.awaitExactly(world, staffName, SCREEN_TIMEOUT);
                assertAbsent("home.screen");
                assertAbsent("engHome.screen");
            }
            default -> throw new IllegalArgumentException("首頁只收房務首頁／工務首頁／主管首頁，實際「"
                    + homeChinese + "」");
        }

        Map<String, Object> row = world.backend().staffAccountRow(staff.id());
        Object failedCount = row.get("failed_login_count");
        if (!(failedCount instanceof Number number) || number.intValue() != 0) {
            throw new AssertionError(
                    "後端權威狀態不符：登入成功後 failed_login_count 應清零，實際為 " + failedCount);
        }
        if (row.get("locked_until") != null) {
            throw new AssertionError(
                    "後端權威狀態不符：登入成功後 locked_until 應為 null，實際為 " + row.get("locked_until"));
        }
    }

    private void assertAbsent(String id) {
        if (!world.driver().findElements(world.byTestId(id)).isEmpty()) {
            throw new AssertionError("畫面上不應出現 " + id + "，實際找得到");
        }
    }
}
