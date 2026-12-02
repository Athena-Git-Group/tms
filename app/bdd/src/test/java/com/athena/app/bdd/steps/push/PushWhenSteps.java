package com.athena.app.bdd.steps.push;

import com.athena.app.bdd.AppiumWorld;
import io.cucumber.java.zh_tw.當;

public class PushWhenSteps {

    private final AppiumWorld world;

    public PushWhenSteps(AppiumWorld world) {
        this.world = world;
    }

    @當("{string} 點開這則推播")
    public void tapThisPush(String staffName) {
        world.tapPushNotification();
    }
}
