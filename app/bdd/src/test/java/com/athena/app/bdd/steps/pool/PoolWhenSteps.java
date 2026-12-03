package com.athena.app.bdd.steps.pool;

import com.athena.app.bdd.AppiumWorld;
import io.cucumber.java.zh_tw.當;

public class PoolWhenSteps {

    private final AppiumWorld world;

    public PoolWhenSteps(AppiumWorld world) {
        this.world = world;
    }

    @當("{string} 在 App 打開待認領")
    public void openPool(String staffName) {
        PoolDept.ensureOnPool(world, world.staff(staffName));
    }
}
