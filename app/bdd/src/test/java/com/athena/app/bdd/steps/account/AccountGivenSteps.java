package com.athena.app.bdd.steps.account;

import com.athena.app.bdd.AppiumWorld;
import io.cucumber.java.zh_tw.假設;

public class AccountGivenSteps {

    private final AppiumWorld world;

    public AccountGivenSteps(AppiumWorld world) {
        this.world = world;
    }

    @假設("這支手機是共用手機，沒有記住任何帳號")
    public void phoneIsSharedWithoutRememberedAccount() {
        world.postBackdoorJson("/remembered-account", "{\"employee\":null}");
    }

    // Cucumber expression 把裸的 / 當成替代字的分隔符，所以要跳脫成 \/。
    @假設("{string} 的員工編號密碼為 {string} \\/ {string}")
    public void staffHasCredentials(String staffName, String employeeNo, String password) {
        world.setStaffCredentials(staffName, employeeNo, password);
    }
}
