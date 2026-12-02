package com.athena.app.bdd.steps.account;

import com.athena.app.bdd.AppiumWorld;
import io.cucumber.java.zh_tw.當;

import java.time.Duration;

public class AccountWhenSteps {

    private static final Duration ELEMENT_TIMEOUT = Duration.ofSeconds(8);

    private final AppiumWorld world;

    public AccountWhenSteps(AppiumWorld world) {
        this.world = world;
    }

    @當("{string} 在共用手機畫面輸入員工編號 {string} 密碼 {string} 並登入")
    public void loginOnSharedDeviceScreen(String staffName, String staffId, String password) {
        world.typeInto("login.shared-device.staff-id-field", ELEMENT_TIMEOUT, staffId);
        world.typeInto("login.password-field", ELEMENT_TIMEOUT, password);
        world.tapWhenEnabled("login.submit-button", ELEMENT_TIMEOUT);
    }
}
